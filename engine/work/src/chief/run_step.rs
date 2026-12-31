//! Card E3006. `step`, the one function that decides for a plan that runs
//! (CONTRACTS-30.md 8.5 and 8.6), with the facts that it reads, the effects
//! that it gives and the prompts of a plan. Pure: no clock, no store, no
//! await. `run.rs` gathers the facts and applies the effects.
//!
//! **Where a lane is** is read from the plan alone, so the plan in the store
//! is the only state:
//!
//! | The lane | Its tasks and steps | It waits for |
//! |---|---|---|
//! | `WAITING` | | the owner's yes to a change, the lane it is after, a slot, the week of its account |
//! | `STARTING`, no `workspace_id` | | its workspace, found by the driver |
//! | `STARTING` | | the setup of its workspace (cut by a restart: once more, `waits` `WAITS_SETUP`) |
//! | `RUNNING`, no `chat_id` | | its chat, found by the driver |
//! | `RUNNING` | a task `RUNNING` | the turn of the task's prompt |
//! | `RUNNING` | tasks done, `REVIEW` `RUNNING` | the turn of the fixes of round `rounds` |
//! | `RUNNING` | tasks done, `OWNER_TEST` `RUNNING` | the turn of the owner's note |
//! | `REVIEW` | `REVIEW` `RUNNING`, no `chat_id` | the chat of the reviewer, found by the driver |
//! | `REVIEW`, `waits` empty | `REVIEW` `RUNNING` | the verdict of round `rounds + 1` |
//! | `REVIEW`, `waits` `WAITS_VERDICT` | `REVIEW` `RUNNING` | the verdict, asked a second time |
//! | `REVIEW`, `waits` `WAITS_FIXES` | `REVIEW` `RUNNING` | "fix" is in: the end of the reviewer's turn |
//! | `REVIEW` | `REVIEW` `DONE` | "merge" is in: the end of the reviewer's turn |
//! | `NEEDS_YOU` | `OWNER_TEST` `RUNNING` | the owner's answer to the item `item_id` |
//! | `NEEDS_YOU` | a task `WAITING` | the owner's answer to the item of the plan that the task names |
//! | `IN_REVIEW` | | its pull request, then the merge |
//!
//! **An effect is given once**, in the step that moves the plan to the state
//! that asks for it: with the same facts again, the plan is as it is and
//! nothing is given. **A restart loses none**: with `Facts::resumed`, `step`
//! gives again each effect that the stored plan asked for and that the facts
//! do not show as done. Each is safe to repeat: a prompt and an item have an
//! ID that `step` makes from the IDs of the plan (`id_of`), the same at each
//! call; a workspace, a chat and a pull request are looked for before they
//! are made (`run.rs`).

use std::collections::BTreeMap;

use super::worker_report;
use bastion_core::limits::{CHIEF_WAKE_ANSWER_BYTES, PLAN_LANES_AT_ONCE, PLAN_REVIEW_ROUNDS, PR_BODY_MAX_BYTES, PR_TITLE_MAX};
use bastion_core::text;
use bastion_protocol::pb;
use bastion_protocol::pb::WorkerOutcome;
use bastion_protocol::pb::{PlanLaneState as LaneState, PlanStepKind as StepKind, PlanStepState as StepState, PlanTaskState as TaskState};
use sha2::{Digest, Sha256};

/// The agent of a lane that names none, as `create_chat` reads an empty
/// agent.
pub(crate) const DEFAULT_AGENT: &str = "claude";

/// `PlanLane.waits` of a lane in `REVIEW` whose reviewer ended a turn with
/// no verdict and was asked once more (8.6 rule 5).
pub(crate) const WAITS_VERDICT: &str = "waits for the reviewer's verdict, asked a second time";

/// `PlanLane.waits` of a lane in `REVIEW` whose reviewer said "fix": the
/// fixes go to the lane's chat when the reviewer's turn is over (8.6 rules 4
/// and 6).
pub(crate) const WAITS_FIXES: &str = "the review asks for fixes: waits for the reviewer to end its turn";

/// `PlanLane.waits` of a lane in `REVIEW` whose reviewer said "merge".
const WAITS_REVIEWER: &str = "the review says merge: waits for the reviewer to end its turn";

/// `PlanLane.waits` of a lane that does not start because Chief changed the
/// plan after the owner's yes (8.1, 8.5 rule 1).
const WAITS_YES: &str = "waits for your yes to the change";

/// `PlanLane.waits` while the owner tests (8.5 rule 5).
const WAITS_TEST: &str = "waits for your test";

/// `PlanLane.waits` of a lane in `STARTING` whose setup a restart cut, and
/// that was asked once more: it is not asked again until the next restart.
const WAITS_SETUP: &str = "a restart cut the setup of its workspace: it runs once more";

/// 8.6 rule 6: the compare of the files could not run, and the lane fails
/// closed.
const UNCHECKED: &str = "the reviewer's changes could not be checked";

/// The choices of a `TEST` item (section 7).
pub(crate) const WORKS: &str = "works";
pub(crate) const DOES_NOT_WORK: &str = "does_not_work";

/// 8.6 rule 5: the points of the "stop" of a reviewer that gave no verdict.
const NO_VERDICT: &str = "the reviewer gave no verdict";

/// Why a turn failed whose process ended while the engine ran.
const PROCESS_ENDED: &str = "the process of its agent ended";

// ------------------------------------------------------------- the prompts
//
// Each is sent with the author `bastion`, so the agent reads "From Bastion,
// not from the owner:" and an empty line before it (5.2). A place to fill is
// a name between braces (`fill`).

/// 8.5 rule 3: one task. `{said}` and `{answer}` are empty or end with an
/// empty line.
const TASK_PROMPT: &str = "\
{title}

This is task {number} of {count} of \"{lane}\", a part of the plan \"{plan}\" that the owner approved. Do this task, and nothing else.

{prompt}

{said}{answer}When it is done:
1. Run this project's own check, and fix what it finds.
2. Commit this task alone, then stop. Do not push and do not open a pull request: Bastion does both after the steps of the plan.";

/// The owner's own words of the items of a task, in a task prompt and for
/// the reviewer. `{items}`: one line for each item.
const SAID: &str = "What the owner said, in his own words:\n{items}";

/// The answer to the question that a task waited for.
const ANSWERED: &str = "The owner was asked: {question}\nHis answer: {answer}";

/// 8.6 rule 2: the first round of a review. `{tasks}`: `REVIEW_TASK` for
/// each task.
const REVIEW_PROMPT: &str = "\
Review \"{lane}\"

You review the work that another agent did in this workspace, for the plan \"{plan}\" that the owner approved. You change no file here: no edit, no formatter, no commit. Bastion compares the files before and after your turn, and the work fails if one changed.

1. Read the diff of this branch against its start: the tool `workspace_info` of the bastion tools names the start, `git diff <start>...HEAD` shows the commits, and `git status` shows what is not committed.
2. Check each task below against the owner's words, one by one: is what he asked for done, and done right?
3. Answer with the tool `review_verdict` of the bastion tools, once, as the last thing you do:
   - \"merge\": every task is done as the owner asked.
   - \"fix\": something must change first. Give `points`: one sentence for each fix, with the file and what is wrong.
   - \"stop\": this work should not go on. Give `points`: why.

The tasks:

{tasks}";

/// One task as the reviewer reads it. `{said}` and `{answer}` as in
/// `TASK_PROMPT`.
const REVIEW_TASK: &str = "Task {number}: {title}\nWhat the agent was told:\n{prompt}\n\n{said}{answer}";

/// 8.6 rule 4: the reviewer is asked again, in the same chat, after the
/// fixes.
const REVIEW_AGAIN_PROMPT: &str = "\
The other agent worked on the fixes that you asked for. This is review round {round} of {rounds}.

Read the diff of this branch against its start again. Check each of your points, and each task against the owner's words. Change no file. Then answer with the tool `review_verdict` of the bastion tools, once: \"merge\", \"fix\" with `points`, or \"stop\" with `points`.";

/// 8.6 rule 5: a reviewer whose turn ended with no verdict.
const VERDICT_PROMPT: &str = "\
Your turn ended with no verdict. Give it now with the tool `review_verdict` of the bastion tools: \"merge\", \"fix\" with `points`, or \"stop\" with `points`. Change no file. With no verdict this time, the review counts as \"stop\".";

/// 8.6 rule 4: the points of a "fix", for the lane's chat.
const FIX_PROMPT: &str = "\
A review asks for these fixes:

{points}

Another agent read your work on \"{lane}\" and asks for them. Fix each point, or say in one sentence why a point is wrong. Run this project's own check. Commit the fixes, then stop. Do not push. The review reads the work again when you stop.";

/// 8.5 rule 5: the owner's note of a test that does not work, for the
/// lane's chat.
const TEST_PROMPT: &str = "\
The owner tested it and says:

{note}

He tested \"{lane}\" and it does not work for him. Fix what he describes. Run this project's own check. Commit the fix, then stop. Do not push. He tests again when you stop.";

/// A turn of the lane's chat that a stop of the engine cut.
const AGAIN_PROMPT: &str = "Bastion restarted while you worked, and your turn was cut. Go on where you were: finish what the last message of Bastion asked, then stop.";

/// A turn of the reviewer that a stop of the engine cut.
const AGAIN_REVIEW_PROMPT: &str = "\
Bastion restarted while you reviewed, and your turn was cut. Go on where you were, and change no file. Then give your verdict with the tool `review_verdict` of the bastion tools: \"merge\", \"fix\" with `points`, or \"stop\" with `points`.";

/// 8.5 rule 6: the body of the pull request of a lane. `{tasks}`: each task
/// and the owner's words.
const PULL_REQUEST_BODY: &str = "{tasks}\n\nMade by Bastion from the plan \"{plan}\".";

/// `template` with each `{name}` that `places` names replaced by its text.
/// A text put in is never read again: braces in the owner's words stay as
/// they are.
fn fill(template: &str, places: &[(&str, &str)]) -> String {
    let mut filled = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(open) = rest.find('{') {
        filled.push_str(&rest[..open]);
        let after = &rest[open + 1..];
        let place = after.find('}').and_then(|close| {
            places
                .iter()
                .find(|(name, _)| *name == &after[..close])
                .map(|(_, text)| (close, text))
        });
        match place {
            Some((close, text)) => {
                filled.push_str(text);
                rest = &after[close + 1..];
            }
            None => {
                filled.push('{');
                rest = after;
            }
        }
    }
    filled.push_str(rest);
    filled
}

// --------------------------------------------------------------- the facts

/// The workspace of a lane.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub(crate) enum Space {
    /// It is being made.
    #[default]
    Making,
    Ready,
    /// Its setup failed: why.
    Failed(String),
    /// A stop of the engine cut its setup: it runs once more, at any step.
    Cut,
    /// It was removed, archived or moved.
    Gone,
}

/// What became of the prompt that a lane waits on (`awaited`).
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub(crate) enum Turn {
    /// Its turn runs, it waits behind another turn, or its chat waits at a
    /// usage limit and goes on by itself: nothing to do.
    #[default]
    Running,
    /// The chat does not hold the prompt.
    Unsent,
    /// The chat holds it and started no turn for it.
    Queued,
    /// Its chat is at rest, and the last turn completed.
    Ended,
    /// Its chat is at rest, and the last turn failed: why.
    Failed(String),
    /// Its chat is at rest, and the last turn ended with its process and
    /// no cause of its own, as a stop of the engine leaves it: the ID of
    /// that turn.
    Cut(String),
}

/// The owner's answer to the `TEST` item of a lane.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub(crate) enum Test {
    /// The item waits for him.
    #[default]
    Open,
    /// The store holds no such item.
    Missing,
    Works,
    /// With his note.
    DoesNotWork(String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum VerdictKind {
    Merge,
    Fix,
    Stop,
}

/// One call of `review_verdict` (8.6 rule 3).
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Verdict {
    pub(crate) kind: VerdictKind,
    /// Sentences. Never empty for `Fix` and `Stop`.
    pub(crate) points: Vec<String>,
}

/// What the engine knows now of one lane.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct LaneFacts {
    /// `WAITING`: the account that a chat of the lane would get is at or
    /// past `PLAN_WEEK_FULL_PERCENT` of its week: its name.
    pub(crate) week_full: Option<String>,
    /// What the lane asked for and does not name yet: its workspace while
    /// `STARTING`, its chat while `RUNNING`, the chat of its reviewer while
    /// `REVIEW`.
    pub(crate) found: Option<String>,
    /// `STARTING`, with a workspace.
    pub(crate) workspace: Space,
    /// The prompt that `turn` tells of: the one of `awaited` when the facts
    /// were gathered. `step` reads `turn` for that prompt only, so the end
    /// of one turn never counts for the next prompt.
    pub(crate) prompt_id: String,
    pub(crate) turn: Turn,
    /// The route and workspace as observed for a new assignment, not the proposal.
    pub(crate) worker: Option<pb::WorkerAttempt>,
    /// Set only for the exact TurnStarted of the dispatched prompt.
    pub(crate) turn_id: String,
    pub(crate) unavailable: Option<String>,
    /// `RUNNING`, before a review step that names no agent: the agent that
    /// the engine picks (8.6 rule 1). Empty: the lane's own.
    pub(crate) reviewer: String,
    /// The verdict that the reviewer gives with this call.
    pub(crate) verdict: Option<Verdict>,
    /// `REVIEW`, when the turn of the reviewer is over: the files that
    /// differ from before the first turn of this round (8.6 rule 6).
    pub(crate) reviewer_changed: Vec<String>,
    /// `REVIEW`, when the turn of the reviewer is over: that compare could
    /// not run. The lane fails closed.
    pub(crate) reviewer_unchecked: bool,
    /// `NEEDS_YOU`, with a `TEST` item: the item that `test` tells of.
    /// `step` reads `test` for that item only.
    pub(crate) item_id: String,
    pub(crate) test: Test,
    /// The stage of its workspace.
    pub(crate) stage: pb::WorkspaceStage,
    /// The address of the pull request of its branch. Empty: none.
    pub(crate) pull_request_url: String,
    /// An effect of the lane could not be applied: why.
    pub(crate) problem: Option<String>,
}

/// What the engine knows now of a plan (8.5): for the workspace of each
/// lane its state, the state of its chat, whether the last turn failed and
/// why, its stage, its PR address, the verdict of its review and the answer
/// of its test item; the count of lanes of this host's plans that hold a
/// slot; and whether the account of each lane is at or past
/// `PLAN_WEEK_FULL_PERCENT` of its week.
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct Facts {
    /// The driver of the plan starts, or an effect of the step before could
    /// not be applied: what the stored plan asked for may not be done.
    /// `step` then gives again every effect that the facts do not show as
    /// done.
    pub(crate) resumed: bool,
    /// The clock of the host, for `Plan.ended_ms` and `ChiefItem.created_ms`.
    pub(crate) now_ms: u64,
    /// The lanes of the other `RUNNING` plans of the host that hold a slot.
    /// `step` adds those of this plan itself.
    pub(crate) slots_elsewhere: usize,
    /// By `lane_id`. A lane with no entry has the facts of `default()`.
    pub(crate) lanes: BTreeMap<String, LaneFacts>,
}

// ------------------------------------------------------------- the effects

/// One thing to do that `step` decided (8.5). The thread of a wake and of a
/// new workspace is the plan's.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Effect {
    /// A workspace of the project, at "Chief steers" with the plan's
    /// thread, unless one made for the lane is found.
    MakeWorkspace { lane_id: String, project_id: String },
    /// The setup of the lane's workspace runs again from the step that
    /// failed: a stop of the engine cut it. A workspace that is not
    /// `FAILED` gets nothing. One that the stop cut before it got the plan's
    /// thread and level gets them first.
    RetryWorkspace { lane_id: String, workspace_id: String },
    /// A chat of the workspace with this agent, unless an empty one that the
    /// plan does not name is found. `reviewer`: for the review step.
    MakeChat {
        lane_id: String,
        workspace_id: String,
        agent: String,
        model: String,
        effort: String,
        title: String,
        reviewer: bool,
    },
    /// A prompt with the author `bastion`. A chat that holds `prompt_id`
    /// gets nothing; one that holds it in its queue with no turn is started.
    SendPrompt {
        lane_id: String,
        chat_id: String,
        prompt_id: String,
        text: String,
    },
    /// The branch is pushed, and its pull request is made unless one is
    /// open.
    OpenPullRequest {
        lane_id: String,
        workspace_id: String,
        title: String,
        body: String,
    },
    /// An item of "Needs you", unless the store holds its `item_id`.
    MakeItem { lane_id: String, item: Box<pb::ChiefItem> },
    /// A line for the thread of the plan (section 6).
    Wake { line: String },
}

impl Effect {
    /// The lane that the effect is for. `None`: a wake.
    pub(crate) fn lane_id(&self) -> Option<&str> {
        match self {
            Effect::MakeWorkspace { lane_id, .. }
            | Effect::RetryWorkspace { lane_id, .. }
            | Effect::MakeChat { lane_id, .. }
            | Effect::SendPrompt { lane_id, .. }
            | Effect::OpenPullRequest { lane_id, .. }
            | Effect::MakeItem { lane_id, .. } => Some(lane_id),
            Effect::Wake { .. } => None,
        }
    }
}

// ------------------------------------------------------------------ the IDs

/// An ID in the form of `new_id` (a UUID of version 4) that is the same for
/// the same parts: what `step` chooses before the thing exists, so that a
/// second try makes no second one.
fn id_of(parts: &[&str]) -> String {
    let mut hash = Sha256::new();
    for part in parts {
        hash.update((part.len() as u64).to_be_bytes());
        hash.update(part.as_bytes());
    }
    let hash = hash.finalize();
    let mut bytes = [0u8; 16];
    bytes.copy_from_slice(&hash[..16]);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let hex: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
    format!("{}-{}-{}-{}-{}", &hex[..8], &hex[8..12], &hex[12..16], &hex[16..20], &hex[20..])
}

fn task_prompt_id(plan: &pb::Plan, lane: &pb::PlanLane, task: &pb::PlanTask) -> String {
    if plan.requires_worker_reports
        && let Some(attempt) = &task.attempt
    {
        return attempt.prompt_id.clone();
    }
    id_of(&["task", &plan.plan_id, &lane.lane_id, &task.task_id])
}

pub(super) fn report_prompt_id(original: &str) -> String {
    id_of(&["worker-report", original])
}

/// The first prompt of review round `round`, from 1.
fn review_prompt_id(plan: &pb::Plan, lane: &pb::PlanLane, round: u32) -> String {
    id_of(&["review", &plan.plan_id, &lane.lane_id, &round.to_string()])
}

fn verdict_prompt_id(plan: &pb::Plan, lane: &pb::PlanLane, round: u32) -> String {
    id_of(&["verdict", &plan.plan_id, &lane.lane_id, &round.to_string()])
}

fn fix_prompt_id(plan: &pb::Plan, lane: &pb::PlanLane, round: u32) -> String {
    id_of(&["fix", &plan.plan_id, &lane.lane_id, &round.to_string()])
}

fn test_prompt_id(plan: &pb::Plan, lane: &pb::PlanLane, item_id: &str) -> String {
    id_of(&["test", &plan.plan_id, &lane.lane_id, item_id])
}

/// The prompt that goes on after the turn `turn_id` was cut.
fn again_prompt_id(plan: &pb::Plan, lane: &pb::PlanLane, turn_id: &str) -> String {
    id_of(&["again", &plan.plan_id, &lane.lane_id, turn_id])
}

/// The `TEST` item after `before`, the one before it (empty: the first).
fn item_id(plan: &pb::Plan, lane: &pb::PlanLane, before: &str) -> String {
    id_of(&["item", &plan.plan_id, &lane.lane_id, before])
}

// ------------------------------------------------------ reading the plan

fn step_at(lane: &pb::PlanLane, kind: StepKind) -> Option<usize> {
    lane.steps.iter().position(|step| step.kind() == kind)
}

/// The agent of the chat of a lane.
pub(crate) fn lane_agent(lane: &pb::PlanLane) -> &str {
    match lane.agent.as_str() {
        "" => DEFAULT_AGENT,
        named => named,
    }
}

/// True for a lane that holds a slot (8.5 rule 1).
pub(crate) fn holds_slot(lane: &pb::PlanLane) -> bool {
    matches!(
        lane.state(),
        LaneState::Starting | LaneState::Running | LaneState::Review | LaneState::NeedsYou
    )
}

/// True for a lane that moves no more.
pub(crate) fn ended(lane: &pb::PlanLane) -> bool {
    matches!(
        lane.state(),
        LaneState::Merged | LaneState::Failed | LaneState::Stopped | LaneState::Dropped
    )
}

/// The number of the item whose answer the task waits for and that has
/// none yet.
fn unanswered(plan: &pb::Plan, task: &pb::PlanTask) -> Option<u32> {
    let number = task.waits_for_item;
    let answered = plan.items.iter().any(|item| item.number == number && !item.answer.is_empty());
    (number != 0 && !answered).then_some(number)
}

/// The prompt that a lane waits on now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Awaited {
    pub(crate) chat_id: String,
    pub(crate) prompt_id: String,
    /// For the chat of a reviewer: the first prompt of the round, whose turn
    /// starts what 8.6 rule 6 compares. Else empty.
    pub(crate) round_prompt_id: String,
}

/// The prompt whose turn the lane waits for, by the table of this file.
/// `None`: it waits for something else. `run.rs` reads `Turn` for it.
pub(crate) fn awaited(plan: &pb::Plan, lane: &pb::PlanLane) -> Option<Awaited> {
    let of_lane = |prompt_id: String| {
        Some(Awaited {
            chat_id: lane.chat_id.clone(),
            prompt_id,
            round_prompt_id: String::new(),
        })
    };
    let running = |kind: StepKind| {
        lane.steps
            .iter()
            .find(|step| step.kind() == kind && step.state() == StepState::Running)
    };
    match lane.state() {
        LaneState::Running if !lane.chat_id.is_empty() => {
            if let Some(task) = lane.tasks.iter().find(|task| task.state() == TaskState::Running) {
                return of_lane(task_prompt_id(plan, lane, task));
            }
            if lane.tasks.iter().any(|task| task.state() == TaskState::Waiting) {
                return None;
            }
            if let Some(review) = running(StepKind::Review) {
                return of_lane(fix_prompt_id(plan, lane, review.rounds));
            }
            running(StepKind::OwnerTest).and_then(|test| of_lane(test_prompt_id(plan, lane, &test.item_id)))
        }
        LaneState::Review => {
            let review = lane.steps.get(step_at(lane, StepKind::Review)?)?;
            if review.chat_id.is_empty() {
                return None;
            }
            let (round, again) = match review.state() {
                StepState::Running if lane.waits == WAITS_FIXES => (review.rounds, false),
                StepState::Running => (review.rounds + 1, lane.waits == WAITS_VERDICT),
                StepState::Done => (review.rounds + 1, false),
                _ => return None,
            };
            let first = review_prompt_id(plan, lane, round);
            Some(Awaited {
                chat_id: review.chat_id.clone(),
                prompt_id: match again {
                    true => verdict_prompt_id(plan, lane, round),
                    false => first.clone(),
                },
                round_prompt_id: first,
            })
        }
        _ => None,
    }
}

// ---------------------------------------------------------------- the texts

/// A text on one line: each run of white space is one space.
fn one_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// `SAID` and `ANSWERED` of a task, each empty or ending with an empty line.
fn said_and_answer(plan: &pb::Plan, task: &pb::PlanTask) -> (String, String) {
    let items: Vec<String> = plan
        .items
        .iter()
        .filter(|item| task.items.contains(&item.number))
        .map(|item| format!("- {}. \"{}\"", item.number, item.said))
        .collect();
    let said = match items.is_empty() {
        true => String::new(),
        false => format!("{}\n\n", fill(SAID, &[("items", &items.join("\n"))])),
    };
    let asked = plan
        .items
        .iter()
        .find(|item| task.waits_for_item != 0 && item.number == task.waits_for_item && !item.answer.is_empty());
    let answer = match asked {
        Some(item) => format!("{}\n\n", fill(ANSWERED, &[("question", &item.note), ("answer", &item.answer)])),
        None => String::new(),
    };
    (said, answer)
}

/// The tasks of a lane that were not dropped, with their number from 1.
fn kept_tasks(lane: &pb::PlanLane) -> impl Iterator<Item = (usize, &pb::PlanTask)> {
    let kept = lane.tasks.iter().filter(|task| task.state() != TaskState::Dropped);
    kept.enumerate().map(|(at, task)| (at + 1, task))
}

pub(super) fn task_text(plan: &pb::Plan, lane: &pb::PlanLane, task: &pb::PlanTask) -> String {
    let number = kept_tasks(lane)
        .find(|(_, kept)| kept.task_id == task.task_id)
        .map_or(1, |(number, _)| number);
    let (said, answer) = said_and_answer(plan, task);
    if plan.requires_worker_reports
        && let Some(attempt) = &task.attempt
        && attempt.report_only
    {
        return worker_report::reminder(&attempt.prompt_id);
    }
    let mut text = fill(
        TASK_PROMPT,
        &[
            ("title", &one_line(&task.title)),
            ("number", &number.to_string()),
            ("count", &kept_tasks(lane).count().to_string()),
            ("lane", &one_line(&lane.title)),
            ("plan", &one_line(&plan.title)),
            ("prompt", task.prompt.trim()),
            ("said", &said),
            ("answer", &answer),
        ],
    );
    if plan.requires_worker_reports {
        worker_report::brief(&mut text, &task_prompt_id(plan, lane, task));
    }
    text
}

/// Check the complete prompt before accepting a resolution. The private
/// answer itself never appears in a plan or a stored effect.
pub(super) fn resolution_fits(plan: &pb::Plan, lane: &pb::PlanLane, task: &pb::PlanTask, resolution: &str) -> bool {
    task_text(plan, lane, task).len() + worker_report::RESOLUTION.len() + resolution.len() <= bastion_core::limits::CHIEF_TEXT_MAX_BYTES
}

fn review_text(plan: &pb::Plan, lane: &pb::PlanLane, round: u32) -> String {
    if round > 1 {
        let places = [("round", round.to_string()), ("rounds", PLAN_REVIEW_ROUNDS.to_string())];
        return fill(REVIEW_AGAIN_PROMPT, &places.each_ref().map(|(name, text)| (*name, text.as_str())));
    }
    let tasks: Vec<String> = kept_tasks(lane)
        .map(|(number, task)| {
            let (said, answer) = said_and_answer(plan, task);
            fill(
                REVIEW_TASK,
                &[
                    ("number", &number.to_string()),
                    ("title", &one_line(&task.title)),
                    ("prompt", task.prompt.trim()),
                    ("said", &said),
                    ("answer", &answer),
                ],
            )
        })
        .collect();
    fill(
        REVIEW_PROMPT,
        &[
            ("lane", &one_line(&lane.title)),
            ("plan", &one_line(&plan.title)),
            ("tasks", tasks.concat().trim_end()),
        ],
    )
}

/// Sentences as a list, one line each.
fn listed(points: &[String]) -> String {
    points
        .iter()
        .map(|point| format!("- {}", one_line(point)))
        .collect::<Vec<_>>()
        .join("\n")
}

/// The title of the pull request of a lane (8.5 rule 6): the lane's title
/// on one line, at most `PR_TITLE_MAX` characters. A lane with no title has
/// that of its first task.
fn pull_request_title(lane: &pb::PlanLane) -> String {
    let named = [lane.title.as_str()]
        .into_iter()
        .chain(lane.tasks.iter().map(|task| task.title.as_str()))
        .map(|title| one_line(&title.replace(char::is_control, " ")))
        .find(|title| !title.is_empty());
    named
        .unwrap_or_else(|| "A lane of a plan".to_string())
        .chars()
        .take(PR_TITLE_MAX)
        .collect()
}

fn pull_request_body(plan: &pb::Plan, lane: &pb::PlanLane) -> String {
    let tasks: Vec<String> = kept_tasks(lane)
        .map(|(_, task)| {
            let said = plan.items.iter().filter(|item| task.items.contains(&item.number));
            let said: Vec<String> = said
                .map(|item| format!("\n  > {}. {}", item.number, one_line(&item.said)))
                .collect();
            format!("- {}{}", one_line(&task.title), said.concat())
        })
        .collect();
    let body = fill(PULL_REQUEST_BODY, &[("tasks", &tasks.join("\n")), ("plan", &one_line(&plan.title))]);
    text::head(&body, PR_BODY_MAX_BYTES).to_string()
}

/// Plan approval measures exactly the text that the owner will have to answer.
pub(super) fn owner_test_fields(lane: &pb::PlanLane) -> (String, String) {
    let title = format!("Test {}", one_line(&lane.title));
    let body = kept_tasks(lane)
        .map(|(_, task)| format!("- {}", one_line(&task.title)))
        .collect::<Vec<_>>()
        .join("\n");
    (title, body)
}

/// 8.5 rule 5: the `TEST` item of a lane.
fn test_item(plan: &pb::Plan, lane: &pb::PlanLane, item_id: &str, known: &LaneFacts, now_ms: u64) -> pb::ChiefItem {
    let choice = |choice_id: &str, label: &str| pb::ChiefChoice {
        choice_id: choice_id.to_string(),
        label: label.to_string(),
    };
    let url = match lane.pull_request_url.is_empty() {
        true => &known.pull_request_url,
        false => &lane.pull_request_url,
    };
    let (title, body) = owner_test_fields(lane);
    pb::ChiefItem {
        item_id: item_id.to_string(),
        thread_id: plan.thread_id.clone(),
        kind: pb::ChiefItemKind::Test as i32,
        workspace_id: lane.workspace_id.clone(),
        title,
        body,
        choices: vec![choice(WORKS, "Works"), choice(DOES_NOT_WORK, "Does not work")],
        pull_request_url: url.clone(),
        created_ms: now_ms,
        plan_id: plan.plan_id.clone(),
        lane_id: lane.lane_id.clone(),
        ..Default::default()
    }
}

/// The one line of the end of a plan (section 6): what merged, what failed
/// and why, what was stopped and what was dropped.
fn ended_line(plan: &pb::Plan) -> String {
    let titles = |state: LaneState| -> Vec<String> {
        let lanes = plan.lanes.iter().filter(|lane| lane.state() == state);
        lanes
            .map(|lane| match state {
                LaneState::Failed => format!("\"{}\" ({})", one_line(&lane.title), one_line(&lane.problem)),
                _ => format!("\"{}\"", one_line(&lane.title)),
            })
            .collect()
    };
    let mut line = format!("Plan \"{}\" ended.", one_line(&plan.title));
    for (word, state, between) in [
        ("Merged", LaneState::Merged, ", "),
        ("Failed", LaneState::Failed, "; "),
        ("Stopped", LaneState::Stopped, ", "),
        ("Dropped", LaneState::Dropped, ", "),
    ] {
        let titles = titles(state);
        if !titles.is_empty() {
            line.push_str(&format!(" {word}: {}.", titles.join(between)));
        }
    }
    line
}

// ------------------------------------------------------------------- step

/// What a lane does about the turn that it waits for.
enum Waited {
    /// Nothing: the turn is not over.
    Still,
    /// The prompt is given again: a restart may have lost it.
    Again,
    /// The turn of this ID was cut by a stop of the engine: it goes on.
    GoOn(String),
    Ended,
    Failed(String),
}

fn waited(turn: Option<&Turn>, resumed: bool) -> Waited {
    match turn {
        None | Some(Turn::Running) => Waited::Still,
        Some(Turn::Unsent | Turn::Queued) if resumed => Waited::Again,
        Some(Turn::Unsent | Turn::Queued) => Waited::Still,
        Some(Turn::Ended) => Waited::Ended,
        Some(Turn::Failed(why)) => Waited::Failed(why.clone()),
        Some(Turn::Cut(turn_id)) if resumed => Waited::GoOn(turn_id.clone()),
        // The engine did not stop: its process ended by itself.
        Some(Turn::Cut(_)) => Waited::Failed(PROCESS_ENDED.to_string()),
    }
}

/// True when the turn that the lane waits for is over, however it ended.
fn over(turn: Option<&Turn>) -> bool {
    matches!(turn, Some(Turn::Ended | Turn::Failed(_) | Turn::Cut(_)))
}

/// One lane of `plan` while `step` moves it. `plan` holds an empty lane in
/// its place, and the lanes before it as this step left them.
struct Moving<'a> {
    plan: &'a pb::Plan,
    facts: &'a Facts,
    known: &'a LaneFacts,
    effects: &'a mut Vec<Effect>,
    // What of `known` this step has not read yet: each is read once, since
    // it tells of the lane as it was when the facts were gathered.
    found: Option<&'a str>,
    verdict: Option<&'a Verdict>,
}

impl Moving<'_> {
    /// What became of the prompt `prompt_id`, when the facts tell of it.
    fn turn(&self, prompt_id: &str) -> Option<&Turn> {
        (self.known.prompt_id == prompt_id).then_some(&self.known.turn)
    }

    fn send(&mut self, lane: &pb::PlanLane, chat_id: &str, prompt_id: String, text: String) {
        self.effects.push(Effect::SendPrompt {
            lane_id: lane.lane_id.clone(),
            chat_id: chat_id.to_string(),
            prompt_id,
            text,
        });
    }

    fn make_workspace(&mut self, lane: &pb::PlanLane) {
        self.effects.push(Effect::MakeWorkspace {
            lane_id: lane.lane_id.clone(),
            project_id: lane.project_id.clone(),
        });
    }

    /// The chat of the lane, or with `review` the chat of the reviewer of
    /// that step.
    fn make_chat(&mut self, lane: &pb::PlanLane, review: Option<&pb::PlanStep>) {
        let title = one_line(&lane.title);
        self.effects.push(Effect::MakeChat {
            lane_id: lane.lane_id.clone(),
            workspace_id: lane.workspace_id.clone(),
            agent: review.map_or(lane.agent.clone(), |review| review.agent.clone()),
            model: review.map_or(lane.model.clone(), |_| String::new()),
            effort: review.map_or(lane.effort.clone(), |_| String::new()),
            title: review.map_or(title.clone(), |_| format!("Review: {title}")),
            reviewer: review.is_some(),
        });
    }

    fn make_item(&mut self, lane: &pb::PlanLane, item_id: &str) {
        self.effects.push(Effect::MakeItem {
            lane_id: lane.lane_id.clone(),
            item: Box::new(test_item(self.plan, lane, item_id, self.known, self.facts.now_ms)),
        });
    }

    fn open_pull_request(&mut self, lane: &pb::PlanLane) {
        self.effects.push(Effect::OpenPullRequest {
            lane_id: lane.lane_id.clone(),
            workspace_id: lane.workspace_id.clone(),
            title: pull_request_title(lane),
            body: pull_request_body(self.plan, lane),
        });
    }

    /// The lane is `FAILED`, with what ran in it, and its thread is woken
    /// (section 6). `why` is cut as a line of a wake is: a list of files
    /// can be long.
    fn fail(&mut self, lane: &mut pb::PlanLane, why: String) {
        let why = text::head(&why, CHIEF_WAKE_ANSWER_BYTES).to_string();
        let mut reported = false;
        for task in lane.tasks.iter_mut().filter(|task| {
            task.state() == TaskState::Running
                || task.state() == TaskState::Waiting && task.attempt.as_ref().is_some_and(|a| a.has_resolution)
        }) {
            if self.plan.requires_worker_reports
                && let Some(attempt) = &mut task.attempt
            {
                reported = true;
                if attempt.outcome() != WorkerOutcome::Interrupted {
                    attempt.outcome = WorkerOutcome::Failed as i32;
                }
                attempt.ended_ms = self.facts.now_ms;
                attempt.has_resolution = false;
                attempt.diagnostic.clone_from(&why);
            }
            task.state = TaskState::Failed as i32;
            task.problem.clone_from(&why);
        }
        for step in lane.steps.iter_mut().filter(|step| step.state() == StepState::Running) {
            step.state = StepState::Failed as i32;
        }
        lane.state = LaneState::Failed as i32;
        lane.waits.clear();
        // The durable notice for an attempt is recorded with the plan.
        if !reported {
            self.effects.push(Effect::Wake {
                line: format!(
                    "Plan \"{}\": the lane \"{}\" failed: {}",
                    one_line(&self.plan.title),
                    one_line(&lane.title),
                    one_line(&why)
                ),
            });
        }
        lane.problem = why;
    }

    /// 8.6 rule 6. True: the reviewer changed files, or that could not be
    /// checked, and the lane failed.
    fn reviewer_changed(&mut self, lane: &mut pb::PlanLane) -> bool {
        if self.known.reviewer_unchecked {
            self.fail(lane, UNCHECKED.to_string());
            return true;
        }
        if self.known.reviewer_changed.is_empty() {
            return false;
        }
        self.fail(
            lane,
            format!("the reviewer changed files: {}", self.known.reviewer_changed.join(", ")),
        );
        true
    }

    /// The lane that `lane` is after, when the plan has it.
    fn before(&self, lane: &pb::PlanLane) -> Option<&pb::PlanLane> {
        let lanes = self.plan.lanes.iter();
        lanes
            .filter(|_| !lane.after_lane_id.is_empty())
            .find(|first| first.lane_id == lane.after_lane_id)
    }

    /// 8.5 rule 1: why a `WAITING` lane does not start. `None`: it starts.
    /// The owner's yes comes first (8.1): it is for one version of the
    /// plan, and a change by Chief after it (`changed_ms`) takes it away
    /// until he starts the plan again.
    fn blocked(&self, lane: &pb::PlanLane) -> Option<String> {
        if !crate::chief::plan::approved(self.plan) {
            return Some(WAITS_YES.to_string());
        }
        if let Some(first) = self.before(lane).filter(|first| first.state() != LaneState::Merged) {
            return Some(format!("waits for {} to merge", one_line(&first.title)));
        }
        let held = self.plan.lanes.iter().filter(|other| holds_slot(other)).count() + self.facts.slots_elsewhere;
        if held >= PLAN_LANES_AT_ONCE {
            return Some("waits for a free slot".to_string());
        }
        if let Some(why) = &self.known.unavailable {
            return Some(why.clone());
        }
        self.known
            .week_full
            .as_ref()
            .map(|account| format!("waits for the weekly limit of {account}"))
    }

    /// The turn of the prompt `prompt_id` of the lane's chat after its tasks
    /// (`what`: the fixes of a review, the fix after a test). True: it
    /// ended, and the lane goes on. False: the lane waits on, or failed.
    /// `text` is the prompt, to give it once more.
    fn chat_turn_ended(
        &mut self,
        lane: &mut pb::PlanLane,
        what: &str,
        prompt_id: String,
        text: impl FnOnce(&pb::PlanLane) -> String,
    ) -> bool {
        match waited(self.turn(&prompt_id), self.facts.resumed) {
            Waited::Still => {}
            Waited::Again => {
                let text = text(lane);
                self.send(lane, &lane.chat_id, prompt_id, text);
            }
            Waited::GoOn(turn_id) => self.send(
                lane,
                &lane.chat_id,
                again_prompt_id(self.plan, lane, &turn_id),
                AGAIN_PROMPT.to_string(),
            ),
            Waited::Failed(why) => self.fail(lane, format!("{what} failed: {why}")),
            Waited::Ended => return true,
        }
        false
    }

    /// Moves the lane as far as the facts let it.
    fn go(&mut self, lane: &mut pb::PlanLane) {
        if let Some(problem) = &self.known.problem
            && !ended(lane)
        {
            self.fail(lane, problem.clone());
            return;
        }
        // Each pass ends the step of the lane, or moves it to a state that
        // the next pass reads: no pass comes back to a state it left.
        loop {
            let moved = match lane.state() {
                LaneState::Waiting => self.waiting(lane),
                LaneState::Starting => self.starting(lane),
                LaneState::Running => self.running(lane),
                LaneState::Review => self.review(lane),
                LaneState::NeedsYou => self.needs_you(lane),
                LaneState::InReview => self.in_review(lane),
                LaneState::Merged | LaneState::Failed | LaneState::Stopped | LaneState::Dropped | LaneState::Unspecified => false,
            };
            if !moved {
                return;
            }
        }
    }

    fn waiting(&mut self, lane: &mut pb::PlanLane) -> bool {
        // The lane that it is after ended with no merge: this one can
        // never start, and the plan must be able to end.
        let never = self.before(lane).filter(|first| ended(first) && first.state() != LaneState::Merged);
        if let Some(needed) = never.map(|first| one_line(&first.title)) {
            self.fail(lane, format!("It needed {needed}, which did not merge."));
            return false;
        }
        if let Some(waits) = self.blocked(lane) {
            lane.waits = waits;
            return false;
        }
        lane.waits.clear();
        lane.state = LaneState::Starting as i32;
        self.make_workspace(lane);
        false
    }

    /// 8.5 rule 2.
    fn starting(&mut self, lane: &mut pb::PlanLane) -> bool {
        if lane.workspace_id.is_empty() {
            match self.found.take() {
                // The facts that found it hold its state too: a setup that a
                // restart cut is seen in this same step.
                Some(workspace_id) => lane.workspace_id = workspace_id.to_string(),
                None => {
                    if self.facts.resumed {
                        self.make_workspace(lane);
                    }
                    return false;
                }
            }
        }
        match &self.known.workspace {
            Space::Making => {}
            Space::Ready => {
                if let Some(why) = &self.known.unavailable {
                    lane.waits.clone_from(why);
                    return false;
                }
                lane.state = LaneState::Running as i32;
                lane.waits.clear();
                self.make_chat(lane, None);
            }
            // An engine that stops fails every workspace that it was
            // making: the setup runs once more, at whatever step it is seen.
            // `WAITS_SETUP` says that it was asked; a restart asks again.
            Space::Cut if lane.waits != WAITS_SETUP || self.facts.resumed => self.retry_workspace(lane),
            Space::Cut => {}
            Space::Failed(_) if self.facts.resumed => self.retry_workspace(lane),
            Space::Failed(why) => self.fail(lane, format!("its workspace could not be set up: {why}")),
            Space::Gone => self.fail(lane, "its workspace is gone".to_string()),
        }
        false
    }

    fn retry_workspace(&mut self, lane: &mut pb::PlanLane) {
        lane.waits = WAITS_SETUP.to_string();
        self.effects.push(Effect::RetryWorkspace {
            lane_id: lane.lane_id.clone(),
            workspace_id: lane.workspace_id.clone(),
        });
    }

    /// A claim is data until the matching turn has ended normally. Never let
    /// the legacy "continue after a cut" prompt replay a reported assignment.
    fn reported_turn(&mut self, lane: &mut pb::PlanLane, at: usize) -> bool {
        let Some(attempt) = &mut lane.tasks[at].attempt else {
            self.fail(lane, "The worker assignment is missing.".into());
            return false;
        };
        let prompt = attempt.prompt_id.clone();
        let Some(turn) = self.turn(&prompt) else { return false };
        if !self.known.turn_id.is_empty() {
            if !attempt.turn_id.is_empty() && attempt.turn_id != self.known.turn_id {
                attempt.outcome = WorkerOutcome::Interrupted as i32;
                self.fail(lane, "The worker turn was replaced.".into());
                return false;
            }
            attempt.turn_id.clone_from(&self.known.turn_id);
            attempt.has_resolution = false;
        }
        match turn {
            Turn::Running => return false,
            Turn::Unsent | Turn::Queued => {
                if let Some(why) = &self.known.unavailable {
                    lane.waits.clone_from(why);
                } else if self.facts.resumed || !lane.waits.is_empty() {
                    lane.waits.clear();
                    let text = task_text(self.plan, lane, &lane.tasks[at]);
                    self.send(lane, &lane.chat_id, prompt, text);
                }
                return false;
            }
            Turn::Failed(why) => {
                self.fail(lane, why.clone());
                return false;
            }
            Turn::Cut(_) => {
                attempt.outcome = WorkerOutcome::Interrupted as i32;
                self.fail(lane, "The worker turn was interrupted or replaced.".into());
                return false;
            }
            Turn::Ended => {}
        }
        if attempt.turn_id.is_empty() || self.known.turn_id.is_empty() {
            attempt.outcome = WorkerOutcome::Interrupted as i32;
            self.fail(lane, "The worker turn could not be verified.".into());
            return false;
        }
        if attempt.report.is_none() && !attempt.report_only {
            if let Some(why) = &self.known.unavailable {
                lane.waits.clone_from(why);
                return false;
            }
            lane.waits.clear();
            worker_report::request_missing(attempt, self.facts.now_ms);
            let id = attempt.prompt_id.clone();
            self.send(lane, &lane.chat_id, id.clone(), worker_report::reminder(&id));
            return false;
        }
        let outcome = worker_report::finish(attempt, self.facts.now_ms);
        match outcome {
            WorkerOutcome::Completed => {
                lane.tasks[at].state = TaskState::Done as i32;
                lane.waits.clear();
                true
            }
            WorkerOutcome::Blocked | WorkerOutcome::Partial | WorkerOutcome::Unconfirmed => {
                lane.state = LaneState::NeedsYou as i32;
                lane.waits.clone_from(&attempt.diagnostic);
                false
            }
            _ => {
                let why = attempt.diagnostic.clone();
                self.fail(lane, why);
                false
            }
        }
    }

    /// 8.5 rule 3, then the steps in their order.
    fn running(&mut self, lane: &mut pb::PlanLane) -> bool {
        if lane.chat_id.is_empty() {
            match self.found.take() {
                Some(chat_id) => lane.chat_id = chat_id.to_string(),
                None => {
                    if let Some(why) = &self.known.unavailable {
                        lane.waits.clone_from(why);
                    } else if self.facts.resumed || !lane.waits.is_empty() {
                        lane.waits.clear();
                        self.make_chat(lane, None);
                    }
                    return false;
                }
            }
        }
        if let Some(at) = lane.tasks.iter().position(|task| task.state() == TaskState::Running) {
            if self.plan.requires_worker_reports {
                return self.reported_turn(lane, at);
            }
            let prompt_id = task_prompt_id(self.plan, lane, &lane.tasks[at]);
            match waited(self.turn(&prompt_id), self.facts.resumed) {
                Waited::Still => return false,
                Waited::Again => {
                    let text = task_text(self.plan, lane, &lane.tasks[at]);
                    self.send(lane, &lane.chat_id, prompt_id, text);
                    return false;
                }
                Waited::GoOn(turn_id) => {
                    self.send(
                        lane,
                        &lane.chat_id,
                        again_prompt_id(self.plan, lane, &turn_id),
                        AGAIN_PROMPT.to_string(),
                    );
                    return false;
                }
                Waited::Failed(why) => {
                    let title = one_line(&lane.tasks[at].title);
                    lane.tasks[at].state = TaskState::Failed as i32;
                    lane.tasks[at].problem.clone_from(&why);
                    self.fail(lane, format!("the task \"{title}\" failed: {why}"));
                    return false;
                }
                Waited::Ended => {
                    lane.tasks[at].state = TaskState::Done as i32;
                    return true;
                }
            }
        }
        if let Some(at) = lane.tasks.iter().position(|task| task.state() == TaskState::Waiting) {
            if let Some(number) = unanswered(self.plan, &lane.tasks[at]) {
                lane.state = LaneState::NeedsYou as i32;
                lane.waits = format!("waits for your answer to {number}");
                return false;
            }
            if self.plan.requires_worker_reports {
                if let Some(why) = &self.known.unavailable {
                    lane.waits.clone_from(why);
                    return false;
                }
                let Some(mut attempt) = self.known.worker.clone() else {
                    self.fail(lane, "The assigned worker is unavailable.".into());
                    return false;
                };
                attempt.prompt_id = task_prompt_id(self.plan, lane, &lane.tasks[at]);
                if let Some(prior) = &lane.tasks[at].attempt {
                    if prior.workspace_created_ms != attempt.workspace_created_ms {
                        self.fail(lane, "The assigned workspace was replaced before the task resumed.".into());
                        return false;
                    }
                    attempt.has_resolution = prior.has_resolution;
                }
                attempt.started_ms = self.facts.now_ms;
                lane.tasks[at].attempt = Some(attempt);
                lane.waits.clear();
            }
            lane.tasks[at].state = TaskState::Running as i32;
            let (prompt_id, text) = (
                task_prompt_id(self.plan, lane, &lane.tasks[at]),
                task_text(self.plan, lane, &lane.tasks[at]),
            );
            self.send(lane, &lane.chat_id, prompt_id, text);
            return false;
        }
        if let Some(at) = step_at(lane, StepKind::Review) {
            match lane.steps[at].state() {
                StepState::Waiting | StepState::Unspecified => {
                    // 8.6 rule 1: the step's agent, else the one that the
                    // engine picked, else the lane's own.
                    if lane.steps[at].agent.is_empty() {
                        lane.steps[at].agent = match self.known.reviewer.as_str() {
                            "" => lane_agent(lane).to_string(),
                            picked => picked.to_string(),
                        };
                    }
                    lane.steps[at].state = StepState::Running as i32;
                    lane.state = LaneState::Review as i32;
                    lane.waits.clear();
                    match lane.steps[at].chat_id.is_empty() {
                        true => self.make_chat(lane, Some(&lane.steps[at])),
                        false => {
                            let round = lane.steps[at].rounds + 1;
                            let chat_id = lane.steps[at].chat_id.clone();
                            self.send(
                                lane,
                                &chat_id,
                                review_prompt_id(self.plan, lane, round),
                                review_text(self.plan, lane, round),
                            );
                        }
                    }
                    return false;
                }
                // The lane's chat works on the fixes of round `rounds`.
                StepState::Running => {
                    let round = lane.steps[at].rounds;
                    let points = lane.steps[at].note.clone();
                    let fixes = fix_prompt_id(self.plan, lane, round);
                    if !self.chat_turn_ended(lane, "the fixes of the review", fixes, |lane| fix_text(lane, &points)) {
                        return false;
                    }
                    lane.state = LaneState::Review as i32;
                    let chat_id = lane.steps[at].chat_id.clone();
                    self.send(
                        lane,
                        &chat_id,
                        review_prompt_id(self.plan, lane, round + 1),
                        review_text(self.plan, lane, round + 1),
                    );
                    return false;
                }
                StepState::Done | StepState::Off | StepState::Failed => {}
            }
        }
        if let Some(at) = step_at(lane, StepKind::OwnerTest) {
            match lane.steps[at].state() {
                StepState::Waiting | StepState::Unspecified => {
                    let first = item_id(self.plan, lane, "");
                    self.ask_test(lane, at, first);
                    return false;
                }
                // The lane's chat works on what the owner said of the item.
                StepState::Running => {
                    let note = lane.steps[at].note.clone();
                    let says = test_prompt_id(self.plan, lane, &lane.steps[at].item_id);
                    if !self.chat_turn_ended(lane, "the fix after the owner's test", says, |lane| test_text(lane, &note)) {
                        return false;
                    }
                    let next = item_id(self.plan, lane, &lane.steps[at].item_id);
                    self.ask_test(lane, at, next);
                    return false;
                }
                StepState::Done | StepState::Off | StepState::Failed => {}
            }
        }
        // 8.5 rule 6. A branch that is merged already gets no second pull
        // request: rule 7 reads the merge.
        lane.state = LaneState::InReview as i32;
        lane.waits.clear();
        if self.known.stage == pb::WorkspaceStage::Merged {
            return true;
        }
        self.open_pull_request(lane);
        false
    }

    /// 8.5 rule 5: the owner tests, with the item `item_id`.
    fn ask_test(&mut self, lane: &mut pb::PlanLane, at: usize, item_id: String) {
        lane.steps[at].state = StepState::Running as i32;
        lane.steps[at].item_id.clone_from(&item_id);
        lane.state = LaneState::NeedsYou as i32;
        lane.waits = WAITS_TEST.to_string();
        self.make_item(lane, &item_id);
    }

    /// 8.6.
    fn review(&mut self, lane: &mut pb::PlanLane) -> bool {
        let Some(at) = step_at(lane, StepKind::Review) else {
            lane.state = LaneState::Running as i32;
            return true;
        };
        if lane.steps[at].chat_id.is_empty() {
            match self.found.take() {
                Some(chat_id) => {
                    lane.steps[at].chat_id = chat_id.to_string();
                    let round = lane.steps[at].rounds + 1;
                    self.send(
                        lane,
                        chat_id,
                        review_prompt_id(self.plan, lane, round),
                        review_text(self.plan, lane, round),
                    );
                }
                None if self.facts.resumed => self.make_chat(lane, Some(&lane.steps[at])),
                None => {}
            }
            return false;
        }
        let chat_id = lane.steps[at].chat_id.clone();
        match lane.steps[at].state() {
            // "fix" is in. When the reviewer's turn is over, the points go
            // to the lane's chat (rule 4), unless the rounds ran out.
            StepState::Running if lane.waits == WAITS_FIXES => {
                let (round, points) = (lane.steps[at].rounds, lane.steps[at].note.clone());
                if !over(self.turn(&review_prompt_id(self.plan, lane, round))) || self.reviewer_changed(lane) {
                    return false;
                }
                if round >= PLAN_REVIEW_ROUNDS {
                    self.fail(lane, format!("the review asked for fixes {round} times, the last time:\n{points}"));
                    return false;
                }
                lane.state = LaneState::Running as i32;
                lane.waits.clear();
                self.send(lane, &lane.chat_id, fix_prompt_id(self.plan, lane, round), fix_text(lane, &points));
                false
            }
            StepState::Running => {
                if let Some(verdict) = self.verdict.take() {
                    lane.steps[at].note = listed(&verdict.points);
                    match verdict.kind {
                        VerdictKind::Merge => {
                            lane.steps[at].state = StepState::Done as i32;
                            lane.waits = WAITS_REVIEWER.to_string();
                        }
                        VerdictKind::Fix => {
                            lane.steps[at].rounds += 1;
                            lane.waits = WAITS_FIXES.to_string();
                        }
                        VerdictKind::Stop => {
                            let points = lane.steps[at].note.clone();
                            self.fail(lane, format!("the review said stop:\n{points}"));
                            return false;
                        }
                    }
                    return true;
                }
                let round = lane.steps[at].rounds + 1;
                let again = lane.waits == WAITS_VERDICT;
                let prompt_id = match again {
                    true => verdict_prompt_id(self.plan, lane, round),
                    false => review_prompt_id(self.plan, lane, round),
                };
                match waited(self.turn(&prompt_id), self.facts.resumed) {
                    Waited::Still => {}
                    Waited::Again if again => self.send(lane, &chat_id, prompt_id, VERDICT_PROMPT.to_string()),
                    Waited::Again => self.send(lane, &chat_id, prompt_id, review_text(self.plan, lane, round)),
                    Waited::GoOn(turn_id) => self.send(
                        lane,
                        &chat_id,
                        again_prompt_id(self.plan, lane, &turn_id),
                        AGAIN_REVIEW_PROMPT.to_string(),
                    ),
                    // Rule 5: a turn that ended with no verdict, however it ended.
                    Waited::Ended | Waited::Failed(_) => {
                        if self.reviewer_changed(lane) {
                            return false;
                        }
                        if again {
                            lane.steps[at].note = NO_VERDICT.to_string();
                            self.fail(lane, format!("the review said stop: {NO_VERDICT}"));
                            return false;
                        }
                        lane.waits = WAITS_VERDICT.to_string();
                        self.send(
                            lane,
                            &chat_id,
                            verdict_prompt_id(self.plan, lane, round),
                            VERDICT_PROMPT.to_string(),
                        );
                    }
                }
                false
            }
            // "merge" is in. The lane goes on when the reviewer's turn is
            // over and it changed no file (rule 6).
            StepState::Done => {
                let round = lane.steps[at].rounds + 1;
                if !over(self.turn(&review_prompt_id(self.plan, lane, round))) {
                    return false;
                }
                if self.reviewer_changed(lane) {
                    lane.steps[at].state = StepState::Failed as i32;
                    return false;
                }
                lane.state = LaneState::Running as i32;
                lane.waits.clear();
                true
            }
            // No review runs: back to the steps.
            StepState::Waiting | StepState::Off | StepState::Failed | StepState::Unspecified => {
                lane.state = LaneState::Running as i32;
                true
            }
        }
    }

    fn needs_you(&mut self, lane: &mut pb::PlanLane) -> bool {
        // A checked owner resolution is the only transition out of this wait.
        if self.plan.requires_worker_reports && lane.tasks.iter().any(|task| task.state() == TaskState::Running) {
            return false;
        }
        let test = lane
            .steps
            .iter()
            .position(|step| step.kind() == StepKind::OwnerTest && step.state() == StepState::Running);
        let Some(at) = test else {
            // A task waits for the owner's answer to an item of the plan.
            let next = lane.tasks.iter().find(|task| task.state() == TaskState::Waiting);
            if let Some(number) = next.and_then(|task| unanswered(self.plan, task)) {
                lane.waits = format!("waits for your answer to {number}");
                return false;
            }
            lane.state = LaneState::Running as i32;
            lane.waits.clear();
            return true;
        };
        let tested = (self.known.item_id == lane.steps[at].item_id).then_some(&self.known.test);
        match tested {
            None | Some(Test::Open) => false,
            Some(Test::Missing) => {
                if self.facts.resumed {
                    let item_id = lane.steps[at].item_id.clone();
                    self.make_item(lane, &item_id);
                }
                false
            }
            Some(Test::Works) => {
                lane.steps[at].state = StepState::Done as i32;
                lane.state = LaneState::Running as i32;
                lane.waits.clear();
                true
            }
            Some(Test::DoesNotWork(note)) => {
                lane.steps[at].note.clone_from(note);
                lane.state = LaneState::Running as i32;
                lane.waits.clear();
                let prompt_id = test_prompt_id(self.plan, lane, &lane.steps[at].item_id);
                self.send(lane, &lane.chat_id, prompt_id, test_text(lane, note));
                false
            }
        }
    }

    /// 8.5 rules 6 and 7. The pull request of the lane is the one that it
    /// names: one that was closed on its branch before the lane opened its
    /// own is not the end of the lane.
    fn in_review(&mut self, lane: &mut pb::PlanLane) -> bool {
        let closed = self.known.stage == pb::WorkspaceStage::Closed;
        if lane.pull_request_url.is_empty() && !closed {
            lane.pull_request_url.clone_from(&self.known.pull_request_url);
        }
        let named = !lane.pull_request_url.is_empty();
        match self.known.stage {
            pb::WorkspaceStage::Merged => {
                lane.state = LaneState::Merged as i32;
                lane.waits.clear();
            }
            pb::WorkspaceStage::Closed if named && lane.pull_request_url == self.known.pull_request_url => {
                self.fail(lane, "its pull request was closed without a merge".to_string());
            }
            _ if !named && self.facts.resumed => self.open_pull_request(lane),
            _ => {}
        }
        false
    }
}

fn fix_text(lane: &pb::PlanLane, points: &str) -> String {
    fill(FIX_PROMPT, &[("points", points), ("lane", &one_line(&lane.title))])
}

fn test_text(lane: &pb::PlanLane, note: &str) -> String {
    fill(TEST_PROMPT, &[("note", note.trim()), ("lane", &one_line(&lane.title))])
}

/// Moves the lane at `at` of `plan`, with what the facts hold for it.
/// `first`: this step has not read `found` and `verdict` of the lane yet.
fn move_lane(plan: &mut pb::Plan, at: usize, facts: &Facts, effects: &mut Vec<Effect>, first: bool) {
    let unknown = LaneFacts::default();
    let mut lane = std::mem::take(&mut plan.lanes[at]);
    let known = facts.lanes.get(&lane.lane_id).unwrap_or(&unknown);
    Moving {
        plan,
        facts,
        known,
        effects,
        found: known.found.as_deref().filter(|_| first),
        verdict: known.verdict.as_ref().filter(|_| first),
    }
    .go(&mut lane);
    plan.lanes[at] = lane;
}

/// The one function that decides (8.5), pure: the plan as it is stored and
/// the facts of now give the plan as it is next and what to do for it. It
/// moves each lane through the states of 8.5 and its review step through
/// the rules of 8.6. With nothing to do, the plan comes back as it is and
/// no effect. A plan that is not `RUNNING` comes back as it is.
pub(crate) fn step(mut plan: pb::Plan, facts: &Facts) -> (pb::Plan, Vec<Effect>) {
    let mut effects = Vec::new();
    if plan.state() != pb::PlanState::Running {
        return (plan, effects);
    }
    // The lanes are moved in their order: an earlier one takes a slot first.
    for at in 0..plan.lanes.len() {
        move_lane(&mut plan, at, facts, &mut effects, true);
    }
    // A lane that ended, or that left its slot, in this step frees the
    // lanes that wait for it, wherever they are in the list: they are
    // looked at again until none of them moves.
    loop {
        let mut moved = false;
        for at in 0..plan.lanes.len() {
            if plan.lanes[at].state() == LaneState::Waiting {
                move_lane(&mut plan, at, facts, &mut effects, false);
                moved |= plan.lanes[at].state() != LaneState::Waiting;
            }
        }
        if !moved {
            break;
        }
    }
    // Checked proposals have a change time, even when they have no lanes.
    // An empty record without a revision gives recovery no evidence of completion.
    let has_work_or_revision = !plan.lanes.is_empty() || !plan.items.is_empty() || plan.changed_ms != 0;
    if has_work_or_revision && plan.lanes.iter().all(ended) {
        plan.state = pb::PlanState::Done as i32;
        plan.ended_ms = facts.now_ms;
        effects.push(Effect::Wake { line: ended_line(&plan) });
    }
    (plan, effects)
}

#[cfg(test)]
mod tests {
    use bastion_protocol::ids::is_valid_id;

    use super::*;

    fn item(number: u32, said: &str, kind: pb::PlanItemKind, note: &str) -> pb::PlanItem {
        pb::PlanItem {
            number,
            said: said.into(),
            kind: kind as i32,
            note: note.into(),
            ..Default::default()
        }
    }

    fn task(task_id: &str, title: &str, items: &[u32]) -> pb::PlanTask {
        pb::PlanTask {
            task_id: task_id.into(),
            items: items.to_vec(),
            title: title.into(),
            kind: "copy".into(),
            size: "S".into(),
            prompt: format!("Do this: {title}."),
            state: TaskState::Waiting as i32,
            ..Default::default()
        }
    }

    fn a_step(kind: StepKind, state: StepState) -> pb::PlanStep {
        pb::PlanStep {
            kind: kind as i32,
            state: state as i32,
            ..Default::default()
        }
    }

    fn lane(lane_id: &str, title: &str, tasks: Vec<pb::PlanTask>, steps: Vec<pb::PlanStep>) -> pb::PlanLane {
        pb::PlanLane {
            lane_id: lane_id.into(),
            title: title.into(),
            project_id: "project-1".into(),
            tasks,
            steps,
            state: LaneState::Waiting as i32,
            ..Default::default()
        }
    }

    /// A lane that waits for its merge, whatever the facts: with it a plan
    /// does not end when its other lanes do.
    fn open_lane() -> pb::PlanLane {
        pb::PlanLane {
            state: LaneState::InReview as i32,
            workspace_id: "w-z".into(),
            chat_id: "c-z".into(),
            pull_request_url: "https://github.com/acme/app/pull/9".into(),
            ..lane("z", "Another lane", vec![], vec![])
        }
    }

    fn plan(lanes: Vec<pb::PlanLane>) -> pb::Plan {
        pb::Plan {
            plan_id: "plan-1".into(),
            thread_id: "thread-1".into(),
            title: "Ten things".into(),
            state: pb::PlanState::Running as i32,
            items: vec![
                item(1, "In Settings it says Recieve, fix that", pb::PlanItemKind::Task, ""),
                item(2, "The orange of the Run button is too bright", pb::PlanItemKind::Task, ""),
                item(
                    9,
                    "Make the accent darker",
                    pb::PlanItemKind::QuestionForOwner,
                    "The accent of the Mac app, or the orange of 2?",
                ),
            ],
            lanes,
            started_ms: 1_000,
            ..Default::default()
        }
    }

    const NOW: u64 = 5_000;

    fn facts(lanes: Vec<(&str, LaneFacts)>) -> Facts {
        Facts {
            now_ms: NOW,
            lanes: lanes.into_iter().map(|(lane_id, known)| (lane_id.to_string(), known)).collect(),
            ..Default::default()
        }
    }

    fn resumed(lanes: Vec<(&str, LaneFacts)>) -> Facts {
        Facts {
            resumed: true,
            ..facts(lanes)
        }
    }

    #[test]
    fn e4802_recovery_does_not_infer_completion_from_an_empty_unversioned_record() {
        let mut stored = plan(Vec::new());
        stored.items.clear();
        let facts = resumed(Vec::new());
        let (unchanged, effects) = step(stored.clone(), &facts);
        assert_eq!(unchanged, stored);
        assert!(effects.is_empty());

        // A checked proposal can legitimately have no worker lanes.
        stored.changed_ms = stored.started_ms;
        let (finished, effects) = step(stored, &facts);
        assert_eq!(finished.state(), pb::PlanState::Done);
        assert!(matches!(effects.as_slice(), [Effect::Wake { .. }]));
    }

    fn found(id: &str) -> LaneFacts {
        LaneFacts {
            found: Some(id.into()),
            ..Default::default()
        }
    }

    fn space(workspace: Space) -> LaneFacts {
        LaneFacts {
            workspace,
            ..Default::default()
        }
    }

    fn given(kind: VerdictKind, points: &[&str]) -> Option<Verdict> {
        Some(Verdict {
            kind,
            points: points.iter().map(|point| point.to_string()).collect(),
        })
    }

    fn wake(line: &str) -> Effect {
        Effect::Wake { line: line.into() }
    }

    /// A plan under test. Each `go` is one step; the same facts once more
    /// then change nothing and give nothing (the rule of the card), at
    /// every step of every test.
    struct Run {
        plan: pb::Plan,
    }

    impl Run {
        fn of(lanes: Vec<pb::PlanLane>) -> Run {
            Run { plan: plan(lanes) }
        }

        fn go(&mut self, facts: Facts) -> Vec<Effect> {
            let (next, effects) = step(self.plan.clone(), &facts);
            if !facts.resumed {
                let (again, nothing) = step(next.clone(), &facts);
                assert_eq!(nothing, [], "the same facts twice give nothing");
                assert_eq!(again, next, "the same facts twice change nothing");
            }
            self.plan = next;
            effects
        }

        fn lane(&self, lane_id: &str) -> &pb::PlanLane {
            self.plan.lanes.iter().find(|lane| lane.lane_id == lane_id).expect("the lane")
        }

        fn state(&self, lane_id: &str) -> LaneState {
            self.lane(lane_id).state()
        }

        fn step_of(&self, lane_id: &str, kind: StepKind) -> &pb::PlanStep {
            self.lane(lane_id).steps.iter().find(|step| step.kind() == kind).expect("the step")
        }

        /// The facts of the turn that the lane waits for, as the driver
        /// gathers them: for the prompt of `awaited`.
        fn turn(&self, lane_id: &str, turn: Turn) -> LaneFacts {
            let awaited = awaited(&self.plan, self.lane(lane_id)).expect("the lane waits for a turn");
            LaneFacts {
                prompt_id: awaited.prompt_id,
                turn,
                ..Default::default()
            }
        }

        /// The answer to the test item of the lane.
        fn test(&self, lane_id: &str, test: Test) -> LaneFacts {
            LaneFacts {
                item_id: self.step_of(lane_id, StepKind::OwnerTest).item_id.clone(),
                test,
                ..Default::default()
            }
        }

        /// From `WAITING` to its first prompt: the workspace `w-<lane>`
        /// and the chat `c-<lane>`. The effects of the last step.
        fn start(&mut self, lane_id: &str) -> Vec<Effect> {
            let made = self.go(facts(vec![]));
            assert!(
                made.contains(&Effect::MakeWorkspace {
                    lane_id: lane_id.into(),
                    project_id: "project-1".into()
                }),
                "{made:?}"
            );
            assert_eq!(self.go(facts(vec![(lane_id, found(&format!("w-{lane_id}")))])), []);
            let chat = self.go(facts(vec![(lane_id, space(Space::Ready))]));
            assert!(matches!(chat.as_slice(), [Effect::MakeChat { reviewer: false, .. }]), "{chat:?}");
            self.go(facts(vec![(lane_id, found(&format!("c-{lane_id}")))]))
        }

        /// The turn that the lane waits for ends.
        fn turn_ends(&mut self, lane_id: &str) -> Vec<Effect> {
            let ended = self.turn(lane_id, Turn::Ended);
            self.go(facts(vec![(lane_id, ended)]))
        }
    }

    /// The one prompt of these effects: its chat, its ID and its text.
    fn sent(effects: &[Effect]) -> (&str, &str, &str) {
        match effects {
            [
                Effect::SendPrompt {
                    chat_id, prompt_id, text, ..
                },
            ] => (chat_id, prompt_id, text),
            other => panic!("not one prompt: {other:?}"),
        }
    }

    fn review_steps(review: StepState, test: StepState) -> Vec<pb::PlanStep> {
        vec![a_step(StepKind::Review, review), a_step(StepKind::OwnerTest, test)]
    }

    // ----------------------------------------------------- 8.5 rule 1

    #[test]
    fn e3006_a_waiting_lane_says_which_of_its_three_limits_holds_it() {
        assert_eq!(PLAN_LANES_AT_ONCE, 3);
        let one = |id: &str, title: &str| lane(id, title, vec![task(&format!("t-{id}"), "A task", &[1])], vec![]);
        let mut after = one("b", "The badge");
        after.after_lane_id = "a".into();
        let mut run = Run::of(vec![
            one("a", "The button"),
            after,
            one("c", "Typos"),
            one("d", "Colors"),
            one("e", "Labels"),
        ]);
        // One lane of another plan of the host holds a slot: two are left.
        let one_elsewhere = Facts {
            slots_elsewhere: 1,
            ..facts(vec![])
        };
        let made = run.go(one_elsewhere.clone());
        let workspace = |lane_id: &str| Effect::MakeWorkspace {
            lane_id: lane_id.into(),
            project_id: "project-1".into(),
        };
        assert_eq!(made, [workspace("a"), workspace("c")], "in the order of the lanes");
        let states: Vec<(LaneState, &str)> = run.plan.lanes.iter().map(|lane| (lane.state(), lane.waits.as_str())).collect();
        assert_eq!(
            states,
            [
                (LaneState::Starting, ""),
                (LaneState::Waiting, "waits for The button to merge"),
                (LaneState::Starting, ""),
                (LaneState::Waiting, "waits for a free slot"),
                (LaneState::Waiting, "waits for a free slot"),
            ]
        );
        // The other plan gives its slot back: one more lane starts.
        assert_eq!(run.go(facts(vec![])), [workspace("d")]);
        assert_eq!(
            (run.state("e"), run.lane("e").waits.as_str()),
            (LaneState::Waiting, "waits for a free slot")
        );
        // A lane that is merged holds no slot, and frees the lane after it:
        // the earlier lane takes the slot.
        run.plan.lanes[0].state = LaneState::Merged as i32;
        assert_eq!(run.go(facts(vec![])), [workspace("b")]);
        assert_eq!(run.lane("b").waits, "");
        assert_eq!(run.lane("e").waits, "waits for a free slot");

        // The week of the account, when nothing else holds the lane.
        let week = |account: Option<&str>| LaneFacts {
            week_full: account.map(str::to_string),
            ..Default::default()
        };
        let mut run = Run::of(vec![one("a", "The button")]);
        assert_eq!(run.go(facts(vec![("a", week(Some("work")))])), []);
        assert_eq!(
            (run.state("a"), run.lane("a").waits.as_str()),
            (LaneState::Waiting, "waits for the weekly limit of work")
        );
        // A slot comes before the week in what the lane says.
        let full = Facts {
            slots_elsewhere: 3,
            ..facts(vec![("a", week(Some("work")))])
        };
        assert_eq!(run.go(full), []);
        assert_eq!(run.lane("a").waits, "waits for a free slot");
        assert_eq!(run.go(facts(vec![("a", week(None))])), [workspace("a")]);
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Starting, ""));
    }

    // ----------------------------------------------------- 8.5 rule 2

    #[test]
    fn e3006_a_starting_lane_takes_its_workspace_and_a_failed_setup_fails_it() {
        let lanes = || vec![lane("a", "The button", vec![task("t1", "Fix Recieve", &[1])], vec![]), open_lane()];
        let mut run = Run::of(lanes());
        assert_eq!(
            run.go(facts(vec![])),
            [Effect::MakeWorkspace {
                lane_id: "a".into(),
                project_id: "project-1".into()
            }]
        );
        assert_eq!((run.state("a"), run.lane("a").workspace_id.as_str()), (LaneState::Starting, ""));
        // The workspace that the driver made: the lane names it.
        assert_eq!(run.go(facts(vec![("a", found("w1"))])), []);
        assert_eq!(run.lane("a").workspace_id, "w1");
        // Its setup runs.
        assert_eq!(run.go(facts(vec![("a", space(Space::Making))])), []);
        assert_eq!(run.state("a"), LaneState::Starting);
        // It is ready: the chat of the lane, with its agent, model and effort.
        run.plan.lanes[0].agent = "codex".into();
        run.plan.lanes[0].model = "gpt-5".into();
        run.plan.lanes[0].effort = "high".into();
        assert_eq!(
            run.go(facts(vec![("a", space(Space::Ready))])),
            [Effect::MakeChat {
                lane_id: "a".into(),
                workspace_id: "w1".into(),
                agent: "codex".into(),
                model: "gpt-5".into(),
                effort: "high".into(),
                title: "The button".into(),
                reviewer: false,
            }]
        );
        assert_eq!((run.state("a"), run.lane("a").chat_id.as_str()), (LaneState::Running, ""));

        // A failed setup: the lane is FAILED, and the thread is woken.
        let mut run = Run::of(lanes());
        run.go(facts(vec![]));
        run.go(facts(vec![("a", found("w1"))]));
        let failed = run.go(facts(vec![("a", space(Space::Failed("git worktree add failed".into())))]));
        assert_eq!(
            failed,
            [wake(
                "Plan \"Ten things\": the lane \"The button\" failed: its workspace could not be set up: git worktree add failed"
            )]
        );
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "its workspace could not be set up: git worktree add failed")
        );
        assert!(!holds_slot(run.lane("a")));
        assert_eq!(run.plan.state(), pb::PlanState::Running, "another lane still runs");

        // A workspace that was removed.
        let mut run = Run::of(lanes());
        run.go(facts(vec![]));
        run.go(facts(vec![("a", found("w1"))]));
        run.go(facts(vec![("a", space(Space::Gone))]));
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "its workspace is gone")
        );

        // The workspace could not be made at all: the effect failed.
        let mut run = Run::of(lanes());
        run.go(facts(vec![]));
        let problem = LaneFacts {
            problem: Some("no project project-1".into()),
            ..Default::default()
        };
        assert_eq!(
            run.go(facts(vec![("a", problem)])),
            [wake("Plan \"Ten things\": the lane \"The button\" failed: no project project-1")]
        );
        assert_eq!(run.state("a"), LaneState::Failed);
    }

    // ----------------------------------------------------- 8.5 rule 3

    #[test]
    fn e3006_the_tasks_of_a_lane_run_one_after_the_other_in_one_chat() {
        let tasks = vec![task("t1", "Fix \"Recieve\"", &[1]), task("t2", "Run button orange", &[2])];
        let mut run = Run::of(vec![lane("a", "Small fixes", tasks, vec![])]);
        let first = run.start("a");
        let (chat_id, first_id, text) = sent(&first);
        assert_eq!(chat_id, "c-a");
        assert!(is_valid_id(first_id), "{first_id}");
        assert_eq!(
            text,
            "Fix \"Recieve\"\n\n\
             This is task 1 of 2 of \"Small fixes\", a part of the plan \"Ten things\" that the owner approved. Do this task, and nothing else.\n\n\
             Do this: Fix \"Recieve\".\n\n\
             What the owner said, in his own words:\n- 1. \"In Settings it says Recieve, fix that\"\n\n\
             When it is done:\n\
             1. Run this project's own check, and fix what it finds.\n\
             2. Commit this task alone, then stop. Do not push and do not open a pull request: Bastion does both after the steps of the plan."
        );
        assert_eq!(run.lane("a").chat_id, "c-a");
        let states = |run: &Run| run.lane("a").tasks.iter().map(pb::PlanTask::state).collect::<Vec<_>>();
        assert_eq!(states(&run), [TaskState::Running, TaskState::Waiting]);

        // Its turn runs, or its prompt waits behind a turn: nothing.
        for turn in [Turn::Running, Turn::Queued, Turn::Unsent] {
            let waits = run.turn("a", turn);
            assert_eq!(run.go(facts(vec![("a", waits)])), []);
        }
        // The end of a turn of another prompt is not the end of this one.
        let other = LaneFacts {
            prompt_id: "another prompt".into(),
            turn: Turn::Ended,
            ..Default::default()
        };
        assert_eq!(run.go(facts(vec![("a", other)])), []);
        assert_eq!(states(&run), [TaskState::Running, TaskState::Waiting]);

        // The turn ended: the task is DONE and the next one starts.
        let second = run.turn_ends("a");
        let (chat_id, second_id, text) = sent(&second);
        assert_eq!(chat_id, "c-a");
        assert!(is_valid_id(second_id) && second_id != first.iter().map(|_| sent(&first).1).next().expect("one"));
        assert!(
            text.starts_with("Run button orange\n\nThis is task 2 of 2 of \"Small fixes\""),
            "{text}"
        );
        assert!(text.contains("- 2. \"The orange of the Run button is too bright\""), "{text}");
        assert!(text.contains("Commit this task alone, then stop."), "{text}");
        assert_eq!(states(&run), [TaskState::Done, TaskState::Running]);
        assert_eq!(run.state("a"), LaneState::Running);

        // The last one ended, and the lane has no step: its pull request.
        let opened = run.turn_ends("a");
        assert_eq!(states(&run), [TaskState::Done, TaskState::Done]);
        assert_eq!(run.state("a"), LaneState::InReview);
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
    }

    #[test]
    fn e3006_a_task_that_waits_for_an_answer_holds_its_lane_then_goes_on() {
        let mut second = task("t2", "Run button orange", &[2]);
        second.waits_for_item = 9;
        let mut run = Run::of(vec![lane(
            "a",
            "Small fixes",
            vec![task("t1", "Fix \"Recieve\"", &[1]), second],
            vec![],
        )]);
        run.start("a");
        // The first task ended; the second waits for the owner's answer to 9.
        assert_eq!(run.turn_ends("a"), []);
        assert_eq!(
            (run.state("a"), run.lane("a").waits.as_str()),
            (LaneState::NeedsYou, "waits for your answer to 9")
        );
        assert_eq!(run.lane("a").tasks[1].state(), TaskState::Waiting);
        assert!(holds_slot(run.lane("a")), "it keeps its slot");
        assert_eq!(awaited(&run.plan, run.lane("a")), None);
        assert_eq!(run.go(facts(vec![])), []);

        // The owner answered (`change_plan`): the lane goes on, and the
        // prompt holds his answer.
        run.plan.items[2].answer = "The orange of the Run button.".into();
        let goes_on = run.go(facts(vec![]));
        let (chat_id, _, text) = sent(&goes_on);
        assert_eq!(chat_id, "c-a");
        assert!(
            text.contains(
                "What the owner said, in his own words:\n- 2. \"The orange of the Run button is too bright\"\n\n\
                 The owner was asked: The accent of the Mac app, or the orange of 2?\nHis answer: The orange of the Run button.\n\n\
                 When it is done:"
            ),
            "{text}"
        );
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Running, ""));
        assert_eq!(run.lane("a").tasks[1].state(), TaskState::Running);

        // A first task that waits: the lane has its chat, and sends nothing.
        let mut first = task("t1", "Run button orange", &[2]);
        first.waits_for_item = 9;
        let mut run = Run::of(vec![lane("a", "Small fixes", vec![first], vec![])]);
        assert_eq!(run.start("a"), []);
        assert_eq!(
            (run.state("a"), run.lane("a").waits.as_str(), run.lane("a").chat_id.as_str()),
            (LaneState::NeedsYou, "waits for your answer to 9", "c-a")
        );
    }

    #[test]
    fn e3006_a_failed_turn_fails_its_task_and_its_lane_and_wakes_the_thread() {
        let tasks = vec![task("t1", "Fix \"Recieve\"", &[1]), task("t2", "Run button orange", &[2])];
        let mut run = Run::of(vec![lane("a", "Small fixes", tasks, vec![]), open_lane()]);
        run.start("a");
        let failed = run.turn("a", Turn::Failed("it was interrupted".into()));
        assert_eq!(
            run.go(facts(vec![("a", failed)])),
            [wake(
                "Plan \"Ten things\": the lane \"Small fixes\" failed: the task \"Fix \"Recieve\"\" failed: it was interrupted"
            )]
        );
        let failed = run.lane("a");
        assert_eq!(
            (failed.state(), failed.problem.as_str()),
            (LaneState::Failed, "the task \"Fix \"Recieve\"\" failed: it was interrupted")
        );
        assert_eq!(
            (failed.tasks[0].state(), failed.tasks[0].problem.as_str()),
            (TaskState::Failed, "it was interrupted")
        );
        assert_eq!(failed.tasks[1].state(), TaskState::Waiting, "the next task never starts");
        assert!(!holds_slot(failed));
        // Nothing more comes of it.
        assert_eq!(run.go(facts(vec![])), []);

        // A process that ended by itself while the engine ran is a failed turn.
        let mut run = Run::of(vec![lane("a", "Small fixes", vec![task("t1", "Fix it", &[1])], vec![])]);
        run.start("a");
        let cut = run.turn("a", Turn::Cut("turn-1".into()));
        run.go(facts(vec![("a", cut)]));
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "the task \"Fix it\" failed: the process of its agent ended")
        );
    }

    // -------------------------------------------------------- 8.6

    /// A lane with one task and a review step, at the first prompt of its
    /// reviewer (the chat `r-a`): the run and that prompt. Another lane
    /// keeps the plan open.
    fn in_review(review: pb::PlanStep, reviewer: &str) -> (Run, Vec<Effect>) {
        let steps = vec![review, a_step(StepKind::OwnerTest, StepState::Off)];
        let reviewed = lane("a", "Share into an idea", vec![task("t1", "The share sheet", &[1])], steps);
        let mut run = Run::of(vec![reviewed, open_lane()]);
        run.start("a");
        let ended = LaneFacts {
            reviewer: reviewer.into(),
            ..run.turn("a", Turn::Ended)
        };
        let chat = run.go(facts(vec![("a", ended)]));
        let agent = run.step_of("a", StepKind::Review).agent.clone();
        assert_eq!(
            chat,
            [Effect::MakeChat {
                lane_id: "a".into(),
                workspace_id: "w-a".into(),
                agent,
                model: String::new(),
                effort: String::new(),
                title: "Review: Share into an idea".into(),
                reviewer: true,
            }]
        );
        assert_eq!(run.state("a"), LaneState::Review);
        assert_eq!(run.step_of("a", StepKind::Review).state(), StepState::Running);
        let asked = run.go(facts(vec![("a", found("r-a"))]));
        assert_eq!(run.step_of("a", StepKind::Review).chat_id, "r-a");
        (run, asked)
    }

    fn verdict(run: &Run, kind: VerdictKind, points: &[&str], turn: Turn) -> Facts {
        let known = LaneFacts {
            verdict: given(kind, points),
            ..run.turn("a", turn)
        };
        facts(vec![("a", known)])
    }

    #[test]
    fn e3006_a_review_that_says_merge_lets_the_lane_go_on() {
        // Rule 1: the step's agent; else the one that the engine picked;
        // else the lane's own.
        let named = pb::PlanStep {
            agent: "opencode".into(),
            ..a_step(StepKind::Review, StepState::Waiting)
        };
        assert_eq!(in_review(named, "codex").0.step_of("a", StepKind::Review).agent, "opencode");
        let unnamed = || a_step(StepKind::Review, StepState::Waiting);
        assert_eq!(in_review(unnamed(), "").0.step_of("a", StepKind::Review).agent, "claude");
        let (mut run, asked) = in_review(unnamed(), "codex");
        assert_eq!(run.step_of("a", StepKind::Review).agent, "codex");

        // Rule 2: its prompt, in the chat of the reviewer.
        let (chat_id, prompt_id, text) = sent(&asked);
        assert_eq!(chat_id, "r-a");
        assert!(is_valid_id(prompt_id));
        assert!(
            text.starts_with("Review \"Share into an idea\"\n\nYou review the work that another agent did"),
            "{text}"
        );
        for part in [
            "You change no file here",
            "Read the diff of this branch against its start",
            "Check each task below against the owner's words, one by one",
            "Answer with the tool `review_verdict` of the bastion tools",
            "Task 1: The share sheet\nWhat the agent was told:\nDo this: The share sheet.\n\n\
             What the owner said, in his own words:\n- 1. \"In Settings it says Recieve, fix that\"",
        ] {
            assert!(text.contains(part), "{part}: {text}");
        }
        assert_eq!(awaited(&run.plan, run.lane("a")).expect("it waits").round_prompt_id, prompt_id);

        // Rule 4, "merge": the step is DONE. The lane goes on when the
        // turn of the reviewer is over.
        assert_eq!(run.go(verdict(&run, VerdictKind::Merge, &[], Turn::Running)), []);
        assert_eq!(run.step_of("a", StepKind::Review).state(), StepState::Done);
        assert_eq!(run.state("a"), LaneState::Review);
        // A second verdict of the same turn changes nothing.
        assert_eq!(run.go(verdict(&run, VerdictKind::Stop, &["No."], Turn::Running)), []);
        assert_eq!(run.step_of("a", StepKind::Review).state(), StepState::Done);
        let opened = run.turn_ends("a");
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::InReview, ""));

        // The verdict and the end of the turn in one step.
        let (mut run, _) = in_review(unnamed(), "codex");
        let opened = run.go(verdict(&run, VerdictKind::Merge, &[], Turn::Ended));
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
    }

    #[test]
    fn e3006_a_review_that_says_fix_sends_its_points_and_asks_again() {
        let (mut run, first) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
        let points = ["  The token is logged in share.swift. ", "No test covers an empty link."];
        assert_eq!(run.go(verdict(&run, VerdictKind::Fix, &points, Turn::Running)), []);
        let review = run.step_of("a", StepKind::Review);
        assert_eq!(
            (review.state(), review.rounds, review.note.as_str()),
            (
                StepState::Running,
                1,
                "- The token is logged in share.swift.\n- No test covers an empty link."
            )
        );
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Review, WAITS_FIXES));

        // The turn of the reviewer is over: the points go to the lane's chat.
        let fixes = run.turn_ends("a");
        let (chat_id, fix_id, text) = sent(&fixes);
        assert_eq!(chat_id, "c-a");
        assert_eq!(
            text,
            "A review asks for these fixes:\n\n\
             - The token is logged in share.swift.\n- No test covers an empty link.\n\n\
             Another agent read your work on \"Share into an idea\" and asks for them. Fix each point, or say in one sentence why a point is wrong. \
             Run this project's own check. Commit the fixes, then stop. Do not push. The review reads the work again when you stop."
        );
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Running, ""));
        assert_eq!(run.step_of("a", StepKind::Review).state(), StepState::Running, "the step runs on");
        assert_eq!(awaited(&run.plan, run.lane("a")).expect("the fixes").prompt_id, fix_id);

        // Its turn ended: the reviewer is asked again, in the same chat.
        let again = run.turn_ends("a");
        let (chat_id, second_id, text) = sent(&again);
        assert_eq!(chat_id, "r-a");
        assert_ne!(second_id, sent(&first).1);
        assert!(
            text.starts_with("The other agent worked on the fixes that you asked for. This is review round 2 of 3."),
            "{text}"
        );
        assert_eq!(run.state("a"), LaneState::Review);

        // "merge" in the second round.
        let opened = run.go(verdict(&run, VerdictKind::Merge, &[], Turn::Ended));
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
        let review = run.step_of("a", StepKind::Review);
        assert_eq!((review.state(), review.rounds, review.note.as_str()), (StepState::Done, 1, ""));
    }

    #[test]
    fn e3006_a_review_with_no_merge_after_its_rounds_fails_the_lane() {
        assert_eq!(PLAN_REVIEW_ROUNDS, 3);
        let (mut run, _) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
        let mut fixes_sent = 0;
        for round in 1..=3 {
            let fix = run.go(verdict(&run, VerdictKind::Fix, &[&format!("Fix {round}.")], Turn::Ended));
            if round == 3 {
                assert_eq!(
                    fix,
                    [wake(
                        "Plan \"Ten things\": the lane \"Share into an idea\" failed: the review asked for fixes 3 times, the last time: - Fix 3."
                    )]
                );
                break;
            }
            assert_eq!(sent(&fix).0, "c-a");
            fixes_sent += 1;
            assert_eq!(sent(&run.turn_ends("a")).0, "r-a");
        }
        assert_eq!(fixes_sent, 2);
        let review = run.step_of("a", StepKind::Review);
        assert_eq!(
            (review.state(), review.rounds, review.note.as_str()),
            (StepState::Failed, 3, "- Fix 3.")
        );
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "the review asked for fixes 3 times, the last time:\n- Fix 3.")
        );
    }

    #[test]
    fn e3006_a_review_that_says_stop_fails_the_lane_with_its_points() {
        let (mut run, _) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
        let stop = run.go(verdict(
            &run,
            VerdictKind::Stop,
            &["It sends the token to a third party."],
            Turn::Running,
        ));
        assert_eq!(
            stop,
            [wake(
                "Plan \"Ten things\": the lane \"Share into an idea\" failed: the review said stop: - It sends the token to a third party."
            )]
        );
        let review = run.step_of("a", StepKind::Review);
        assert_eq!(
            (review.state(), review.note.as_str()),
            (StepState::Failed, "- It sends the token to a third party.")
        );
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "the review said stop:\n- It sends the token to a third party.")
        );
        // The end of its turn changes nothing more.
        assert_eq!(run.go(facts(vec![])), []);
    }

    #[test]
    fn e3006_a_reviewer_with_no_verdict_is_asked_once_more_then_counts_as_stop() {
        let (mut run, first) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
        // Its turn ended with no verdict: it is asked once more.
        let again = run.turn_ends("a");
        let (chat_id, again_id, text) = sent(&again);
        assert_eq!(chat_id, "r-a");
        assert_ne!(again_id, sent(&first).1);
        assert!(
            text.starts_with("Your turn ended with no verdict. Give it now with the tool `review_verdict`"),
            "{text}"
        );
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Review, WAITS_VERDICT));
        let waits = awaited(&run.plan, run.lane("a")).expect("it waits");
        assert_eq!(
            (waits.prompt_id.as_str(), waits.round_prompt_id.as_str()),
            (again_id, sent(&first).1)
        );
        // A second end with none is "stop". A turn that failed gave none either.
        let failed = run.turn("a", Turn::Failed("it was interrupted".into()));
        assert_eq!(
            run.go(facts(vec![("a", failed)])),
            [wake(
                "Plan \"Ten things\": the lane \"Share into an idea\" failed: the review said stop: the reviewer gave no verdict"
            )]
        );
        let review = run.step_of("a", StepKind::Review);
        assert_eq!(
            (review.state(), review.note.as_str()),
            (StepState::Failed, "the reviewer gave no verdict")
        );
        assert_eq!(run.state("a"), LaneState::Failed);

        // The verdict that comes in the second turn counts.
        let (mut run, _) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
        run.turn_ends("a");
        assert_eq!(run.go(verdict(&run, VerdictKind::Fix, &["One thing."], Turn::Running)), []);
        assert_eq!(run.lane("a").waits, WAITS_FIXES);
        // The facts of the driver are then of the first prompt of the round.
        let ended = run.turn_ends("a");
        assert_eq!(sent(&ended).0, "c-a");
    }

    #[test]
    fn e3006_a_reviewer_that_changed_files_fails_the_lane() {
        let changed = |run: &Run| LaneFacts {
            reviewer_changed: vec!["src/share.swift".into(), "notes.txt".into()],
            ..run.turn("a", Turn::Ended)
        };
        let line = "Plan \"Ten things\": the lane \"Share into an idea\" failed: the reviewer changed files: src/share.swift, notes.txt";
        // With "merge", with "fix" and with no verdict at all.
        for said in [Some(VerdictKind::Merge), Some(VerdictKind::Fix), None] {
            let (mut run, _) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
            if let Some(kind) = said {
                assert_eq!(run.go(verdict(&run, kind, &["A point."], Turn::Running)), []);
            }
            let after = changed(&run);
            assert_eq!(run.go(facts(vec![("a", after)])), [wake(line)], "{said:?}");
            assert_eq!(
                (run.state("a"), run.lane("a").problem.as_str()),
                (LaneState::Failed, "the reviewer changed files: src/share.swift, notes.txt"),
                "{said:?}"
            );
            assert_eq!(run.step_of("a", StepKind::Review).state(), StepState::Failed, "{said:?}");
        }
    }

    // ----------------------------------------------------- 8.5 rule 5

    /// A lane with one task and the owner's test, at its first item.
    fn at_the_test() -> (Run, Vec<Effect>) {
        let steps = review_steps(StepState::Off, StepState::Waiting);
        let mut run = Run::of(vec![lane(
            "a",
            "The Run button",
            vec![task("t1", "Run button orange", &[2])],
            steps,
        )]);
        run.start("a");
        let asked = run.turn_ends("a");
        (run, asked)
    }

    fn item_of(effects: &[Effect]) -> &pb::ChiefItem {
        match effects {
            [Effect::MakeItem { lane_id, item }] if lane_id == "a" => item,
            other => panic!("not one item: {other:?}"),
        }
    }

    #[test]
    fn e4675_the_published_test_keeps_only_the_rendered_titles_of_live_tasks() {
        let mut removed = task("t2", "Removed", &[2]);
        removed.state = TaskState::Dropped as i32;
        let current = lane(
            "a",
            "  Launch\n\t today  ",
            vec![task("t1", "  Ready\n\t for  雪", &[1]), removed, task("t3", "Déjà vu", &[2])],
            review_steps(StepState::Off, StepState::Waiting),
        );
        let plan = plan(vec![current]);
        let item = test_item(&plan, &plan.lanes[0], "test-id", &LaneFacts::default(), NOW);
        assert_eq!(item.title, "Test Launch today");
        assert_eq!(item.body, "- Ready for 雪\n- Déjà vu");
    }

    #[test]
    fn e3006_the_owner_tests_and_it_works() {
        let (mut run, asked) = at_the_test();
        let item = item_of(&asked);
        assert!(is_valid_id(&item.item_id));
        assert_eq!(
            *item,
            pb::ChiefItem {
                item_id: item.item_id.clone(),
                thread_id: "thread-1".into(),
                kind: pb::ChiefItemKind::Test as i32,
                workspace_id: "w-a".into(),
                title: "Test The Run button".into(),
                body: "- Run button orange".into(),
                choices: vec![
                    pb::ChiefChoice {
                        choice_id: "works".into(),
                        label: "Works".into()
                    },
                    pb::ChiefChoice {
                        choice_id: "does_not_work".into(),
                        label: "Does not work".into()
                    },
                ],
                created_ms: NOW,
                plan_id: "plan-1".into(),
                lane_id: "a".into(),
                ..Default::default()
            }
        );
        let test = run.step_of("a", StepKind::OwnerTest);
        assert_eq!((test.state(), test.item_id.as_str()), (StepState::Running, item.item_id.as_str()));
        assert_eq!(
            (run.state("a"), run.lane("a").waits.as_str()),
            (LaneState::NeedsYou, "waits for your test")
        );
        // The item waits for him.
        let open = run.test("a", Test::Open);
        assert_eq!(run.go(facts(vec![("a", open)])), []);
        // "works": the step is DONE, and the lane goes to its pull request.
        let works = run.test("a", Test::Works);
        let opened = run.go(facts(vec![("a", works)]));
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
        assert_eq!(run.step_of("a", StepKind::OwnerTest).state(), StepState::Done);
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::InReview, ""));

        // The item has the address of the pull request when one is open.
        let steps = review_steps(StepState::Off, StepState::Waiting);
        let mut run = Run::of(vec![lane(
            "a",
            "The Run button",
            vec![task("t1", "Run button orange", &[2])],
            steps,
        )]);
        run.start("a");
        let with_pull = LaneFacts {
            pull_request_url: "https://github.com/acme/app/pull/7".into(),
            ..run.turn("a", Turn::Ended)
        };
        let asked = run.go(facts(vec![("a", with_pull)]));
        assert_eq!(item_of(&asked).pull_request_url, "https://github.com/acme/app/pull/7");
    }

    #[test]
    fn e3006_the_owner_tests_and_it_does_not_work_twice() {
        let (mut run, asked) = at_the_test();
        let first_item = item_of(&asked).item_id.clone();
        let mut items = vec![first_item.clone()];
        let mut prompts: Vec<String> = Vec::new();
        for note in ["The button is still orange.", "Now it is too dark.\nLook at the Settings page."] {
            // "does_not_work": his note goes to the lane's chat.
            let broken = run.test("a", Test::DoesNotWork(note.into()));
            let told = run.go(facts(vec![("a", broken.clone())]));
            let (chat_id, prompt_id, text) = sent(&told);
            assert_eq!(chat_id, "c-a");
            assert_eq!(
                text,
                format!(
                    "The owner tested it and says:\n\n{note}\n\n\
                     He tested \"The Run button\" and it does not work for him. Fix what he describes. Run this project's own check. \
                     Commit the fix, then stop. Do not push. He tests again when you stop."
                )
            );
            prompts.push(prompt_id.to_string());
            assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Running, ""));
            let test = run.step_of("a", StepKind::OwnerTest);
            assert_eq!((test.state(), test.note.as_str()), (StepState::Running, note));
            // The lane is RUNNING until the turn ends, then a new item.
            let running = run.turn("a", Turn::Running);
            assert_eq!(run.go(facts(vec![("a", running)])), []);
            let again = run.turn_ends("a");
            let item = item_of(&again);
            assert!(!items.contains(&item.item_id), "a new item");
            assert_eq!(run.step_of("a", StepKind::OwnerTest).item_id, item.item_id);
            assert_eq!(run.state("a"), LaneState::NeedsYou);
            items.push(item.item_id.clone());
            // His answer to the item before is not the answer to this one.
            assert_eq!(run.go(facts(vec![("a", broken)])), []);
            assert_eq!(run.state("a"), LaneState::NeedsYou);
        }
        assert_eq!(items.len(), 3);
        assert_ne!(prompts[0], prompts[1]);
        let works = run.test("a", Test::Works);
        let opened = run.go(facts(vec![("a", works)]));
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
    }

    // ------------------------------------------------ 8.5 rules 6 and 7

    #[test]
    fn e3006_in_review_opens_one_pull_request_and_only_one_then_merged_or_closed() {
        let lanes = || {
            let mut after = lane("b", "The badge", vec![task("t3", "A badge", &[2])], vec![]);
            after.after_lane_id = "a".into();
            let tasks = vec![task("t1", "Fix \"Recieve\"", &[1]), task("t2", "Run button\norange", &[2])];
            vec![lane("a", "Small fixes", tasks, vec![]), after]
        };
        let to_review = |run: &mut Run| {
            run.start("a");
            run.turn_ends("a");
            run.turn_ends("a")
        };
        let mut run = Run::of(lanes());
        assert_eq!(
            to_review(&mut run),
            [Effect::OpenPullRequest {
                lane_id: "a".into(),
                workspace_id: "w-a".into(),
                title: "Small fixes".into(),
                body: "- Fix \"Recieve\"\n  > 1. In Settings it says Recieve, fix that\n\
                       - Run button orange\n  > 2. The orange of the Run button is too bright\n\n\
                       Made by Bastion from the plan \"Ten things\"."
                    .into(),
            }]
        );
        assert_eq!(run.state("a"), LaneState::InReview);
        assert!(!holds_slot(run.lane("a")), "a lane that waits for its merge holds no slot");
        // Events of its workspace with no pull request yet: no second one.
        let stage = |stage: pb::WorkspaceStage, url: &str| LaneFacts {
            stage,
            pull_request_url: url.into(),
            ..Default::default()
        };
        for _ in 0..3 {
            assert_eq!(run.go(facts(vec![("a", stage(pb::WorkspaceStage::ReadyForPr, ""))])), []);
        }
        assert_eq!(run.lane("a").pull_request_url, "");
        // It is open: the lane names it, and waits for the merge.
        let url = "https://github.com/acme/app/pull/7";
        assert_eq!(run.go(facts(vec![("a", stage(pb::WorkspaceStage::InReview, url))])), []);
        assert_eq!(run.lane("a").pull_request_url, url);
        assert_eq!(run.go(facts(vec![("a", stage(pb::WorkspaceStage::ReadyToMerge, url))])), []);
        assert_eq!((run.state("a"), run.state("b")), (LaneState::InReview, LaneState::Waiting));
        // Rule 7: merged. The lane after it starts.
        assert_eq!(
            run.go(facts(vec![("a", stage(pb::WorkspaceStage::Merged, url))])),
            [Effect::MakeWorkspace {
                lane_id: "b".into(),
                project_id: "project-1".into()
            }]
        );
        assert_eq!((run.state("a"), run.state("b")), (LaneState::Merged, LaneState::Starting));

        // Closed without a merge: FAILED. It is the pull request that the
        // lane names: one of its branch that was closed before is not.
        let mut run = Run::of(lanes());
        to_review(&mut run);
        let older = "https://github.com/acme/app/pull/3";
        assert_eq!(run.go(facts(vec![("a", stage(pb::WorkspaceStage::Closed, older))])), []);
        assert_eq!((run.state("a"), run.lane("a").pull_request_url.as_str()), (LaneState::InReview, ""));
        assert_eq!(run.go(facts(vec![("a", stage(pb::WorkspaceStage::InReview, url))])), []);
        assert_eq!(run.lane("a").pull_request_url, url);
        // The lane after it can never start: it fails with it, and the plan ends.
        assert_eq!(
            run.go(facts(vec![("a", stage(pb::WorkspaceStage::Closed, url))])),
            [
                wake("Plan \"Ten things\": the lane \"Small fixes\" failed: its pull request was closed without a merge"),
                wake("Plan \"Ten things\": the lane \"The badge\" failed: It needed Small fixes, which did not merge."),
                wake(
                    "Plan \"Ten things\" ended. Failed: \"Small fixes\" (its pull request was closed without a merge); \
                     \"The badge\" (It needed Small fixes, which did not merge.)."
                ),
            ]
        );
        assert_eq!(
            (
                run.state("a"),
                run.lane("a").problem.as_str(),
                run.lane("a").pull_request_url.as_str()
            ),
            (LaneState::Failed, "its pull request was closed without a merge", url)
        );
        assert_eq!((run.state("b"), run.plan.state()), (LaneState::Failed, pb::PlanState::Done));

        // The pull request could not be made: the lane fails with the cause.
        let mut run = Run::of(lanes());
        to_review(&mut run);
        let problem = LaneFacts {
            problem: Some("this project has no GitHub origin".into()),
            ..Default::default()
        };
        run.go(facts(vec![("a", problem)]));
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "this project has no GitHub origin")
        );

        // A branch whose pull request was closed before its last turn
        // ended gets its own.
        let mut run = Run::of(lanes());
        run.start("a");
        run.turn_ends("a");
        let closed = LaneFacts {
            stage: pb::WorkspaceStage::Closed,
            pull_request_url: older.into(),
            ..run.turn("a", Turn::Ended)
        };
        let opened = run.go(facts(vec![("a", closed)]));
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
        assert_eq!((run.state("a"), run.lane("a").pull_request_url.as_str()), (LaneState::InReview, ""));

        // A branch that is merged already when its last turn ends: no
        // pull request is made for it.
        let mut run = Run::of(lanes());
        run.start("a");
        run.turn_ends("a");
        let merged = LaneFacts {
            stage: pb::WorkspaceStage::Merged,
            pull_request_url: url.into(),
            ..run.turn("a", Turn::Ended)
        };
        let next = run.go(facts(vec![("a", merged)]));
        assert!(
            matches!(next.as_slice(), [Effect::MakeWorkspace { lane_id, .. }] if lane_id == "b"),
            "{next:?}"
        );
        assert_eq!((run.state("a"), run.lane("a").pull_request_url.as_str()), (LaneState::Merged, url));
    }

    #[test]
    fn e3006_a_step_that_is_off_is_skipped() {
        let one = |steps: Vec<pb::PlanStep>| {
            let mut run = Run::of(vec![lane("a", "The button", vec![task("t1", "A button", &[1])], steps)]);
            run.start("a");
            let next = run.turn_ends("a");
            (run, next)
        };
        // Both off: straight to the pull request.
        let (run, next) = one(review_steps(StepState::Off, StepState::Off));
        assert!(matches!(next.as_slice(), [Effect::OpenPullRequest { .. }]), "{next:?}");
        assert_eq!(run.state("a"), LaneState::InReview);
        let states: Vec<StepState> = run.lane("a").steps.iter().map(pb::PlanStep::state).collect();
        assert_eq!(states, [StepState::Off, StepState::Off], "an off step stays off");
        // The review off: the owner's test.
        let (run, next) = one(review_steps(StepState::Off, StepState::Waiting));
        assert!(matches!(next.as_slice(), [Effect::MakeItem { .. }]), "{next:?}");
        assert_eq!(run.state("a"), LaneState::NeedsYou);
        // The test off: the review, then the pull request.
        let (mut run, next) = one(review_steps(StepState::Waiting, StepState::Off));
        assert!(matches!(next.as_slice(), [Effect::MakeChat { reviewer: true, .. }]), "{next:?}");
        run.go(facts(vec![("a", found("r-a"))]));
        let merged = LaneFacts {
            verdict: given(VerdictKind::Merge, &[]),
            ..run.turn("a", Turn::Ended)
        };
        let next = run.go(facts(vec![("a", merged)]));
        assert!(matches!(next.as_slice(), [Effect::OpenPullRequest { .. }]), "{next:?}");
        // Both on: the review, then the test, then the pull request.
        let (mut run, _) = one(review_steps(StepState::Waiting, StepState::Waiting));
        run.go(facts(vec![("a", found("r-a"))]));
        let merged = LaneFacts {
            verdict: given(VerdictKind::Merge, &[]),
            ..run.turn("a", Turn::Ended)
        };
        let next = run.go(facts(vec![("a", merged)]));
        assert!(matches!(next.as_slice(), [Effect::MakeItem { .. }]), "{next:?}");
        let works = run.test("a", Test::Works);
        let next = run.go(facts(vec![("a", works)]));
        assert!(matches!(next.as_slice(), [Effect::OpenPullRequest { .. }]), "{next:?}");
    }

    // ------------------------------------- 8.5 rule 1, the other lanes

    fn one(lane_id: &str, title: &str, after: &str) -> pb::PlanLane {
        pb::PlanLane {
            after_lane_id: after.into(),
            ..lane(lane_id, title, vec![task(&format!("t-{lane_id}"), "A task", &[1])], vec![])
        }
    }

    #[test]
    fn e3006_a_lane_fails_when_the_lane_before_it_ended_with_no_merge() {
        let needed = |title: &str, before: &str| {
            format!("Plan \"Ten things\": the lane \"{title}\" failed: It needed {before}, which did not merge.")
        };
        // FAILED: in the step that fails the first lane, the lanes after it
        // fail too, one after the other, wherever they are in the list.
        for reversed in [false, true] {
            let mut lanes = vec![one("a", "The button", ""), one("b", "The badge", "a"), one("c", "The list", "b")];
            if reversed {
                lanes.reverse();
            }
            let mut run = Run::of(lanes);
            run.go(facts(vec![]));
            assert_eq!(run.lane("b").waits, "waits for The button to merge");
            assert_eq!(run.lane("c").waits, "waits for The badge to merge");
            run.go(facts(vec![("a", found("w-a"))]));
            let ended = match reversed {
                false => {
                    "Failed: \"The button\" (its workspace could not be set up: no disk); \
                     \"The badge\" (It needed The button, which did not merge.); \"The list\" (It needed The badge, which did not merge.)."
                }
                true => {
                    "Failed: \"The list\" (It needed The badge, which did not merge.); \
                     \"The badge\" (It needed The button, which did not merge.); \"The button\" (its workspace could not be set up: no disk)."
                }
            };
            assert_eq!(
                run.go(facts(vec![("a", space(Space::Failed("no disk".into())))])),
                [
                    wake("Plan \"Ten things\": the lane \"The button\" failed: its workspace could not be set up: no disk"),
                    wake(&needed("The badge", "The button")),
                    wake(&needed("The list", "The badge")),
                    wake(&format!("Plan \"Ten things\" ended. {ended}")),
                ],
                "reversed: {reversed}"
            );
            assert_eq!(
                (run.state("b"), run.lane("b").problem.as_str(), run.lane("b").waits.as_str()),
                (LaneState::Failed, "It needed The button, which did not merge.", "")
            );
            assert_eq!(
                (run.state("c"), run.lane("c").problem.as_str()),
                (LaneState::Failed, "It needed The badge, which did not merge.")
            );
            assert_eq!(run.plan.state(), pb::PlanState::Done, "the plan can end");
            assert_eq!(run.go(facts(vec![])), [], "the thread is woken once");
        }

        // STOPPED and DROPPED, as card E3005 stores them.
        for (end, word) in [(LaneState::Stopped, "Stopped"), (LaneState::Dropped, "Dropped")] {
            let mut run = Run::of(vec![one("a", "The button", ""), one("b", "The badge", "a"), open_lane()]);
            run.go(facts(vec![]));
            run.plan.lanes[0].state = end as i32;
            assert_eq!(run.go(facts(vec![])), [wake(&needed("The badge", "The button"))], "{end:?}");
            assert_eq!(
                (run.state("b"), run.lane("b").problem.as_str()),
                (LaneState::Failed, "It needed The button, which did not merge."),
                "{end:?}"
            );
            assert_eq!(run.go(facts(vec![])), [], "once: {end:?}");
            // With every lane ended, the plan ends.
            run.plan.lanes[2].state = LaneState::Merged as i32;
            assert_eq!(
                run.go(facts(vec![])),
                [wake(&format!(
                    "Plan \"Ten things\" ended. Merged: \"Another lane\". \
                     Failed: \"The badge\" (It needed The button, which did not merge.). {word}: \"The button\"."
                ))],
                "{end:?}"
            );
        }

        // A lane before it that still runs, or that merged, fails nothing.
        let mut run = Run::of(vec![one("a", "The button", ""), one("b", "The badge", "a")]);
        run.start("a");
        for state in [LaneState::Running, LaneState::Review, LaneState::NeedsYou, LaneState::InReview] {
            run.plan.lanes[0].state = state as i32;
            let (next, _) = step(run.plan.clone(), &facts(vec![]));
            assert_eq!(next.lanes[1].state(), LaneState::Waiting, "{state:?}");
            assert_eq!(next.lanes[1].waits, "waits for The button to merge", "{state:?}");
        }
    }

    #[test]
    fn e3006_a_lane_that_a_step_frees_starts_in_that_step_wherever_it_is_in_the_list() {
        let workspace = |lane_id: &str| Effect::MakeWorkspace {
            lane_id: lane_id.into(),
            project_id: "project-1".into(),
        };
        let merged = LaneFacts {
            stage: pb::WorkspaceStage::Merged,
            ..Default::default()
        };
        // The lane that waits stands before the lane that it is after.
        let mut run = Run::of(vec![one("b", "The badge", "a"), one("a", "The button", "")]);
        run.start("a");
        run.turn_ends("a");
        assert_eq!(
            (run.state("a"), run.state("b"), run.lane("b").waits.as_str()),
            (LaneState::InReview, LaneState::Waiting, "waits for The button to merge")
        );
        assert_eq!(run.go(facts(vec![("a", merged)])), [workspace("b")]);
        assert_eq!(
            (run.state("a"), run.state("b"), run.lane("b").waits.as_str()),
            (LaneState::Merged, LaneState::Starting, "")
        );

        // The lane that waits for a slot stands before the lane that gives its slot back.
        let mut run = Run::of(vec![one("x", "Typos", ""), one("y", "Colors", "")]);
        run.plan.lanes[1].state = LaneState::Starting as i32;
        run.plan.lanes[1].workspace_id = "w-y".into();
        let two_elsewhere = |lanes: Vec<(&str, LaneFacts)>| Facts {
            slots_elsewhere: 2,
            ..facts(lanes)
        };
        assert_eq!(run.go(two_elsewhere(vec![])), []);
        assert_eq!(run.lane("x").waits, "waits for a free slot");
        assert_eq!(
            run.go(two_elsewhere(vec![("y", space(Space::Gone))])),
            [
                wake("Plan \"Ten things\": the lane \"Colors\" failed: its workspace is gone"),
                workspace("x")
            ]
        );
        assert_eq!((run.state("x"), run.lane("x").waits.as_str()), (LaneState::Starting, ""));
    }

    #[test]
    fn e3006_a_lane_starts_only_while_the_plan_has_the_owners_yes() {
        let workspace = |lane_id: &str| Effect::MakeWorkspace {
            lane_id: lane_id.into(),
            project_id: "project-1".into(),
        };
        let tasks = vec![task("t1", "Fix \"Recieve\"", &[1]), task("t2", "Run button orange", &[2])];
        let mut run = Run::of(vec![lane("a", "Small fixes", tasks, vec![])]);
        assert!(run.plan.started_ms >= run.plan.changed_ms, "the owner said yes to this version");
        run.start("a");
        // Chief changes the running plan: two more lanes, and `changed_ms`
        // is after the owner's yes.
        run.plan.lanes.push(one("b", "The badge", ""));
        run.plan.lanes.push(one("c", "The list", ""));
        run.plan.changed_ms = run.plan.started_ms + 500;
        // The new lanes do not start, and say why. The lane that runs goes
        // on to its next task meanwhile.
        let next = run.turn_ends("a");
        assert!(sent(&next).2.starts_with("Run button orange\n\nThis is task 2 of 2"), "{next:?}");
        assert_eq!(run.lane("a").tasks[1].state(), TaskState::Running);
        for waits in ["b", "c"] {
            assert_eq!(
                (run.state(waits), run.lane(waits).waits.as_str()),
                (LaneState::Waiting, "waits for your yes to the change")
            );
        }
        // This reason comes before the three others.
        run.plan.lanes[1].after_lane_id = "a".into();
        let all = Facts {
            slots_elsewhere: 3,
            ..facts(vec![(
                "b",
                LaneFacts {
                    week_full: Some("work".into()),
                    ..Default::default()
                },
            )])
        };
        assert_eq!(run.go(all), []);
        assert_eq!(run.lane("b").waits, "waits for your yes to the change");
        assert_eq!(
            run.go(resumed(vec![]))
                .iter()
                .filter(|effect| effect.lane_id() != Some("a"))
                .count(),
            0
        );
        run.plan.lanes[1].after_lane_id.clear();
        // The lane that runs goes on to the end of its work.
        let opened = run.turn_ends("a");
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
        assert_eq!(
            (run.state("a"), run.state("b"), run.state("c")),
            (LaneState::InReview, LaneState::Waiting, LaneState::Waiting)
        );

        // The owner starts the plan again: `started_ms` is `changed_ms` or later.
        run.plan.started_ms = run.plan.changed_ms;
        assert_eq!(run.go(facts(vec![])), [workspace("b"), workspace("c")]);
        assert_eq!((run.lane("b").waits.as_str(), run.state("c")), ("", LaneState::Starting));
        let mut later = Run::of(vec![one("b", "The badge", "")]);
        later.plan.changed_ms = later.plan.started_ms + 500;
        assert_eq!(later.go(facts(vec![])), []);
        later.plan.started_ms = later.plan.changed_ms + 1;
        assert_eq!(later.go(facts(vec![])), [workspace("b")]);

        // A lane that can never start is failed also with no yes: that
        // starts nothing, and the plan can end.
        let mut run = Run::of(vec![one("a", "The button", ""), one("b", "The badge", "a"), open_lane()]);
        run.plan.lanes[0].state = LaneState::Stopped as i32;
        run.plan.changed_ms = run.plan.started_ms + 500;
        run.go(facts(vec![]));
        assert_eq!(
            (run.state("b"), run.lane("b").problem.as_str()),
            (LaneState::Failed, "It needed The button, which did not merge.")
        );
    }

    // --------------------------------------------- stopped, and the end

    #[test]
    fn e3006_a_stopped_lane_stays_as_it_is_and_holds_no_slot() {
        let one = |id: &str, title: &str| lane(id, title, vec![task(&format!("t-{id}"), "A task", &[1])], vec![]);
        let mut run = Run::of(vec![
            one("a", "The button"),
            one("b", "Typos"),
            one("c", "Colors"),
            one("d", "Labels"),
        ]);
        run.go(facts(vec![]));
        assert_eq!(run.state("d"), LaneState::Waiting, "three at once");
        run.go(facts(vec![("a", found("w-a"))]));
        run.go(facts(vec![("a", space(Space::Ready))]));
        run.go(facts(vec![("a", found("c-a"))]));
        // `stop_plan` of one lane, as card E3005 stores it: its task still
        // says RUNNING.
        let turn = run.turn("a", Turn::Ended);
        run.plan.lanes[0].state = LaneState::Stopped as i32;
        let before = run.lane("a").clone();
        // Whatever the facts say of it, it stays; its slot goes to the next lane.
        let known = LaneFacts {
            verdict: given(VerdictKind::Merge, &[]),
            stage: pb::WorkspaceStage::Merged,
            problem: Some("a late failure".into()),
            ..turn
        };
        assert_eq!(
            run.go(facts(vec![("a", known)])),
            [Effect::MakeWorkspace {
                lane_id: "d".into(),
                project_id: "project-1".into()
            }]
        );
        assert_eq!(*run.lane("a"), before);
        assert_eq!(awaited(&run.plan, run.lane("a")), None);
        assert_eq!(
            run.go(resumed(vec![("a", LaneFacts::default())]))
                .iter()
                .filter(|effect| effect.lane_id() == Some("a"))
                .count(),
            0
        );
    }

    #[test]
    fn e3006_the_plan_is_done_when_every_lane_ended_and_wakes_its_thread_once() {
        let one = |id: &str, title: &str| lane(id, title, vec![task(&format!("t-{id}"), "A task", &[1])], vec![]);
        let mut run = Run::of(vec![
            one("a", "The button"),
            one("b", "Typos"),
            one("c", "Colors"),
            one("d", "Labels"),
        ]);
        run.plan.lanes[2].state = LaneState::Stopped as i32;
        run.plan.lanes[3].state = LaneState::Dropped as i32;
        run.go(facts(vec![]));
        // One lane fails.
        run.go(facts(vec![("b", found("w-b"))]));
        run.go(facts(vec![("b", space(Space::Failed("no disk".into())))]));
        assert_eq!(run.plan.state(), pb::PlanState::Running);
        // The other one runs to its merge.
        run.go(facts(vec![("a", found("w-a"))]));
        run.go(facts(vec![("a", space(Space::Ready))]));
        run.go(facts(vec![("a", found("c-a"))]));
        run.turn_ends("a");
        assert_eq!((run.plan.state(), run.plan.ended_ms), (pb::PlanState::Running, 0));
        let merged = LaneFacts {
            stage: pb::WorkspaceStage::Merged,
            ..Default::default()
        };
        assert_eq!(
            run.go(facts(vec![("a", merged.clone())])),
            [wake(
                "Plan \"Ten things\" ended. Merged: \"The button\". Failed: \"Typos\" (its workspace could not be set up: no disk). \
                 Stopped: \"Colors\". Dropped: \"Labels\"."
            )]
        );
        assert_eq!((run.plan.state(), run.plan.ended_ms), (pb::PlanState::Done, NOW));
        // Once: a plan that is done takes no step, also at a restart.
        assert_eq!(run.go(facts(vec![("a", merged.clone())])), []);
        assert_eq!(run.go(resumed(vec![("a", merged)])), []);

        // A plan that the owner did not start takes none either.
        let mut proposed = plan(vec![one("a", "The button")]);
        proposed.state = pb::PlanState::Proposed as i32;
        assert_eq!(step(proposed.clone(), &resumed(vec![])), (proposed, vec![]));
        // One failed lane is the end of a plan of one lane: both lines.
        let mut run = Run::of(vec![one("a", "The button")]);
        run.go(facts(vec![]));
        run.go(facts(vec![("a", found("w-a"))]));
        assert_eq!(
            run.go(facts(vec![("a", space(Space::Gone))])),
            [
                wake("Plan \"Ten things\": the lane \"The button\" failed: its workspace is gone"),
                wake("Plan \"Ten things\" ended. Failed: \"The button\" (its workspace is gone)."),
            ]
        );
    }

    // ------------------------------------------------- twice, and again

    #[test]
    fn e3006_the_same_facts_twice_give_nothing() {
        // A whole lane, every step of 8.5 and a round of fixes: each fact
        // is applied twice (`Run::go` checks the second time), and each
        // thing is asked for once.
        let steps = review_steps(StepState::Waiting, StepState::Waiting);
        let tasks = vec![task("t1", "Fix \"Recieve\"", &[1]), task("t2", "Run button orange", &[2])];
        let mut run = Run::of(vec![lane("a", "Small fixes", tasks, steps)]);
        let mut all: Vec<Effect> = Vec::new();
        all.extend(run.start("a"));
        all.extend(run.turn_ends("a"));
        all.extend(run.turn_ends("a"));
        all.extend(run.go(facts(vec![("a", found("r-a"))])));
        all.extend(run.go(verdict(&run, VerdictKind::Fix, &["One thing."], Turn::Ended)));
        all.extend(run.turn_ends("a"));
        all.extend(run.go(verdict(&run, VerdictKind::Merge, &[], Turn::Ended)));
        let broken = run.test("a", Test::DoesNotWork("Still wrong.".into()));
        all.extend(run.go(facts(vec![("a", broken)])));
        all.extend(run.turn_ends("a"));
        let works = run.test("a", Test::Works);
        all.extend(run.go(facts(vec![("a", works)])));
        let merged = LaneFacts {
            stage: pb::WorkspaceStage::Merged,
            pull_request_url: "https://github.com/acme/app/pull/7".into(),
            ..Default::default()
        };
        all.extend(run.go(facts(vec![("a", merged)])));
        assert_eq!(run.plan.state(), pb::PlanState::Done);

        let prompts: Vec<&String> = all
            .iter()
            .filter_map(|effect| match effect {
                Effect::SendPrompt { prompt_id, .. } => Some(prompt_id),
                _ => None,
            })
            .collect();
        // Two tasks, two rounds of review, one round of fixes, one fix after the test.
        assert_eq!(prompts.len(), 6);
        let different: std::collections::HashSet<&String> = prompts.iter().copied().collect();
        assert_eq!(different.len(), 6, "each prompt has its own ID");
        let count = |wanted: fn(&Effect) -> bool| all.iter().filter(|effect| wanted(effect)).count();
        assert_eq!(count(|effect| matches!(effect, Effect::MakeChat { reviewer: true, .. })), 1);
        assert_eq!(count(|effect| matches!(effect, Effect::MakeItem { .. })), 2);
        assert_eq!(count(|effect| matches!(effect, Effect::OpenPullRequest { .. })), 1);
        assert_eq!(count(|effect| matches!(effect, Effect::Wake { .. })), 1);
        // With the first prompt, the chat of the reviewer, two items, the
        // pull request and the end: nothing else, and nothing twice.
        assert_eq!(all.len(), 11, "{all:?}");
    }

    #[test]
    fn e3006_after_a_restart_step_gives_again_what_the_facts_do_not_show_as_done() {
        let steps = || review_steps(StepState::Waiting, StepState::Waiting);
        let new = || {
            Run::of(vec![lane(
                "a",
                "Share into an idea",
                vec![task("t1", "The share sheet", &[1])],
                steps(),
            )])
        };
        // STARTING with no workspace: it is made again, unless one is found.
        let mut run = new();
        let made = run.go(facts(vec![]));
        assert_eq!(run.go(facts(vec![])), [], "not at each event");
        assert_eq!(run.go(resumed(vec![])), made);
        assert_eq!(run.go(resumed(vec![("a", found("w-a"))])), []);
        // A setup that the stop of the engine cut is tried once more; one
        // that fails while the engine runs fails the lane (rule 2).
        let cut = space(Space::Failed("the engine stopped during this step".into()));
        assert_eq!(
            run.go(resumed(vec![("a", cut)])),
            [Effect::RetryWorkspace {
                lane_id: "a".into(),
                workspace_id: "w-a".into()
            }]
        );
        assert_eq!(run.state("a"), LaneState::Starting);
        assert_eq!(run.go(resumed(vec![("a", space(Space::Making))])), []);
        // RUNNING with no chat.
        let chat = run.go(facts(vec![("a", space(Space::Ready))]));
        assert_eq!(run.go(resumed(vec![])), chat);
        // A task whose prompt the chat does not hold, or holds in a queue
        // that does not go on: the same prompt, with the same ID.
        let first = run.go(resumed(vec![("a", found("c-a"))]));
        for lost in [Turn::Unsent, Turn::Queued] {
            let known = run.turn("a", lost);
            assert_eq!(run.go(resumed(vec![("a", known)])), first);
        }
        let running = run.turn("a", Turn::Running);
        assert_eq!(run.go(resumed(vec![("a", running)])), []);
        // A turn that the stop of the engine cut goes on, with a prompt
        // that is the same for the same turn.
        let cut = run.turn("a", Turn::Cut("turn-7".into()));
        let goes_on = run.go(resumed(vec![("a", cut.clone())]));
        let (chat_id, again_id, text) = sent(&goes_on);
        assert_eq!((chat_id, text), ("c-a", AGAIN_PROMPT));
        assert!(is_valid_id(again_id) && again_id != sent(&first).1);
        assert_eq!(run.go(resumed(vec![("a", cut)])), goes_on);
        assert_eq!(run.lane("a").tasks[0].state(), TaskState::Running);

        // REVIEW with no chat, then with a prompt that was lost.
        let reviewer = run.turn_ends("a");
        assert_eq!(run.go(resumed(vec![])), reviewer);
        let asked = run.go(resumed(vec![("a", found("r-a"))]));
        let unsent = run.turn("a", Turn::Unsent);
        assert_eq!(run.go(resumed(vec![("a", unsent)])), asked);
        let cut = run.turn("a", Turn::Cut("turn-9".into()));
        let goes_on = run.go(resumed(vec![("a", cut)]));
        assert_eq!((sent(&goes_on).0, sent(&goes_on).2), ("r-a", AGAIN_REVIEW_PROMPT));
        // Asked a second time, and that prompt was lost.
        let again = run.turn_ends("a");
        let unsent = run.turn("a", Turn::Unsent);
        assert_eq!(run.go(resumed(vec![("a", unsent)])), again);
        // A verdict that is in, and a reviewer whose turn was cut: its turn is over.
        assert_eq!(run.go(verdict(&run, VerdictKind::Fix, &["One thing."], Turn::Running)), []);
        let cut = run.turn("a", Turn::Cut("turn-11".into()));
        let fixes = run.go(resumed(vec![("a", cut)]));
        assert_eq!(sent(&fixes).0, "c-a");
        let unsent = run.turn("a", Turn::Unsent);
        assert_eq!(run.go(resumed(vec![("a", unsent)])), fixes);
        run.turn_ends("a");
        run.go(verdict(&run, VerdictKind::Merge, &[], Turn::Running));
        let cut = run.turn("a", Turn::Cut("turn-13".into()));
        // NEEDS_YOU with an item that the store does not hold.
        let item = run.go(resumed(vec![("a", cut)]));
        assert!(matches!(item.as_slice(), [Effect::MakeItem { .. }]), "{item:?}");
        let missing = run.test("a", Test::Missing);
        assert_eq!(run.go(facts(vec![("a", missing.clone())])), []);
        assert_eq!(run.go(resumed(vec![("a", missing)])), item);
        let open = run.test("a", Test::Open);
        assert_eq!(run.go(resumed(vec![("a", open)])), []);
        // The fix after a test, lost.
        let broken = run.test("a", Test::DoesNotWork("Still wrong.".into()));
        let told = run.go(facts(vec![("a", broken)]));
        let unsent = run.turn("a", Turn::Unsent);
        assert_eq!(run.go(resumed(vec![("a", unsent)])), told);
        run.turn_ends("a");
        // IN_REVIEW with no pull request: it is asked for again, until the
        // facts show one.
        let works = run.test("a", Test::Works);
        let opened = run.go(facts(vec![("a", works)]));
        assert!(matches!(opened.as_slice(), [Effect::OpenPullRequest { .. }]), "{opened:?}");
        assert_eq!(run.go(resumed(vec![])), opened);
        let open = LaneFacts {
            stage: pb::WorkspaceStage::InReview,
            pull_request_url: "https://github.com/acme/app/pull/7".into(),
            ..Default::default()
        };
        assert_eq!(run.go(resumed(vec![("a", open)])), []);
        assert_eq!(run.go(resumed(vec![])), [], "the lane names its pull request");
    }

    // ------------------------------------------------------- the texts

    #[test]
    fn e3006_an_id_that_step_chooses_is_a_uuid_and_the_same_each_time() {
        let id = id_of(&["task", "plan-1", "a", "t1"]);
        assert!(is_valid_id(&id), "{id}");
        assert_eq!(id, id_of(&["task", "plan-1", "a", "t1"]));
        // Each part counts, and where one part ends too.
        for other in [
            id_of(&["task", "plan-1", "a", "t2"]),
            id_of(&["task", "plan-2", "a", "t1"]),
            id_of(&["fix", "plan-1", "a", "t1"]),
            id_of(&["task", "plan-1a", "", "t1"]),
            id_of(&["task", "plan-1", "at1"]),
        ] {
            assert!(is_valid_id(&other) && other != id, "{other}");
        }
        let (plan, lane) = (plan(vec![]), lane("a", "A", vec![], vec![]));
        assert_ne!(review_prompt_id(&plan, &lane, 1), review_prompt_id(&plan, &lane, 2));
        assert_ne!(review_prompt_id(&plan, &lane, 1), verdict_prompt_id(&plan, &lane, 1));
        assert_ne!(item_id(&plan, &lane, ""), item_id(&plan, &lane, &item_id(&plan, &lane, "")));
    }

    #[test]
    fn e3006_a_text_that_is_put_in_a_prompt_is_never_read_as_a_place() {
        assert_eq!(fill("{a} and {b}, {c} {", &[("a", "{b}"), ("b", "x")]), "{b} and x, {c} {");
        // The owner's words with braces, and a task with no item.
        let mut run = Run::of(vec![lane("a", "Braces", vec![task("t1", "Use {prompt}", &[])], vec![])]);
        run.plan.lanes[0].tasks[0].prompt = "Write {said} and {answer} as they are.".into();
        let first = run.start("a");
        assert_eq!(
            sent(&first).2,
            "Use {prompt}\n\n\
             This is task 1 of 1 of \"Braces\", a part of the plan \"Ten things\" that the owner approved. Do this task, and nothing else.\n\n\
             Write {said} and {answer} as they are.\n\n\
             When it is done:\n\
             1. Run this project's own check, and fix what it finds.\n\
             2. Commit this task alone, then stop. Do not push and do not open a pull request: Bastion does both after the steps of the plan."
        );
        // A title of a pull request: one line, cut, never empty.
        let mut long = lane(
            "a",
            &"é".repeat(PR_TITLE_MAX + 10),
            vec![task("t1", "A\ttask\u{7}here", &[])],
            vec![],
        );
        assert_eq!(pull_request_title(&long), "é".repeat(PR_TITLE_MAX));
        long.title = " \n ".into();
        assert_eq!(pull_request_title(&long), "A task here");
        long.tasks.clear();
        assert_eq!(pull_request_title(&long), "A lane of a plan");
    }

    // ------------------------------------------------------ card E3011

    #[test]
    fn e3011_a_setup_that_a_restart_cut_runs_once_more_at_any_step() {
        let lanes = || vec![lane("a", "The button", vec![task("t1", "Fix Recieve", &[1])], vec![]), open_lane()];
        let retry = || Effect::RetryWorkspace {
            lane_id: "a".into(),
            workspace_id: "w1".into(),
        };
        // The workspace is found, and its setup was cut: the same step asks
        // for it once more, with no restart of this driver.
        let mut run = Run::of(lanes());
        run.go(facts(vec![]));
        let cut = LaneFacts {
            workspace: Space::Cut,
            ..found("w1")
        };
        assert_eq!(run.go(facts(vec![("a", cut)])), [retry()]);
        assert_eq!(
            (run.state("a"), run.lane("a").workspace_id.as_str(), run.lane("a").waits.as_str()),
            (LaneState::Starting, "w1", WAITS_SETUP)
        );
        // Once: until the setup shows, nothing more.
        assert_eq!(run.go(facts(vec![("a", space(Space::Cut))])), []);
        assert_eq!(run.go(facts(vec![("a", space(Space::Making))])), []);
        // A second restart cut it again: once more.
        assert_eq!(run.go(resumed(vec![("a", space(Space::Cut))])), [retry()]);
        // It is ready: the chat, and the lane says nothing more.
        let chat = run.go(facts(vec![("a", space(Space::Ready))]));
        assert!(matches!(chat.as_slice(), [Effect::MakeChat { reviewer: false, .. }]), "{chat:?}");
        assert_eq!((run.state("a"), run.lane("a").waits.as_str()), (LaneState::Running, ""));

        // At a later step, with the workspace named already.
        let mut run = Run::of(lanes());
        run.go(facts(vec![]));
        run.go(facts(vec![("a", found("w1"))]));
        assert_eq!(run.go(facts(vec![("a", space(Space::Making))])), []);
        assert_eq!(run.go(facts(vec![("a", space(Space::Cut))])), [retry()]);
        // A setup that fails by itself after that fails the lane.
        let failed = run.go(facts(vec![("a", space(Space::Failed("git worktree add failed".into())))]));
        assert_eq!(failed.len(), 1, "{failed:?}");
        assert_eq!(
            (run.state("a"), run.lane("a").problem.as_str()),
            (LaneState::Failed, "its workspace could not be set up: git worktree add failed")
        );
    }

    #[test]
    fn e3011_a_review_whose_files_could_not_be_compared_fails_the_lane_closed() {
        let unchecked = |run: &Run| LaneFacts {
            reviewer_unchecked: true,
            ..run.turn("a", Turn::Ended)
        };
        let line = "Plan \"Ten things\": the lane \"Share into an idea\" failed: the reviewer's changes could not be checked";
        // With "merge", with "fix" and with no verdict at all.
        for said in [Some(VerdictKind::Merge), Some(VerdictKind::Fix), None] {
            let (mut run, _) = in_review(a_step(StepKind::Review, StepState::Waiting), "codex");
            if let Some(kind) = said {
                assert_eq!(run.go(verdict(&run, kind, &["A point."], Turn::Running)), []);
            }
            let after = unchecked(&run);
            assert_eq!(run.go(facts(vec![("a", after)])), [wake(line)], "{said:?}");
            assert_eq!(
                (run.state("a"), run.lane("a").problem.as_str()),
                (LaneState::Failed, UNCHECKED),
                "{said:?}"
            );
            assert_eq!(run.step_of("a", StepKind::Review).state(), StepState::Failed, "{said:?}");
        }
    }

    #[test]
    fn e4801_a_claim_waits_for_its_exact_terminal_event_and_failures_win() {
        let mut p = plan(vec![lane(
            "csv",
            "Export",
            vec![task("fix", "Fix CSV", &[1]), task("sample", "Example", &[2])],
            vec![],
        )]);
        p.requires_worker_reports = true;
        p.lanes[0].state = LaneState::Running as i32;
        p.lanes[0].chat_id = "chat".into();
        let worker = LaneFacts {
            worker: Some(pb::WorkerAttempt::default()),
            ..Default::default()
        };
        let (mut p, effects) = step(p, &facts(vec![("csv", worker.clone())]));
        assert!(matches!(&effects[..],[Effect::SendPrompt{text,..}] if text.contains("report_to_chief")));
        let attempt = p.lanes[0].tasks[0].attempt.as_mut().expect("assignment");
        let prompt_id = attempt.prompt_id.clone();
        attempt.report = Some(pb::WorkerReport {
            outcome: WorkerOutcome::Completed as i32,
            summary: "Done".into(),
            ..Default::default()
        });
        attempt.turn_id = "turn".into();
        let known = LaneFacts {
            prompt_id,
            turn_id: "turn".into(),
            ..worker
        };
        let (p, waiting) = step(p, &facts(vec![("csv", known.clone())]));
        assert!(waiting.is_empty());
        for (turn, turn_id) in [
            (Turn::Failed("Failure".into()), "turn"),
            (Turn::Cut("turn".into()), "turn"),
            (Turn::Ended, "another"),
        ] {
            let (failed, effects) = step(
                p.clone(),
                &resumed(vec![(
                    "csv",
                    LaneFacts {
                        turn,
                        turn_id: turn_id.into(),
                        ..known.clone()
                    },
                )]),
            );
            assert_eq!(failed.lanes[0].state(), LaneState::Failed);
            assert_eq!(failed.lanes[0].tasks[1].state(), TaskState::Waiting);
            assert!(effects.iter().all(|e| matches!(e, Effect::Wake { .. })));
        }
        let terminal = facts(vec![(
            "csv",
            LaneFacts {
                turn: Turn::Ended,
                ..known
            },
        )]);
        let (done, sent) = step(p, &terminal);
        assert_eq!(done.lanes[0].tasks[0].state(), TaskState::Done);
        assert!(matches!(&sent[..],[Effect::SendPrompt{text,..}] if text.contains("Example")));
        assert_eq!(step(done.clone(), &terminal), (done, Vec::new()));
    }

    #[test]
    fn e4801_missing_report_asks_once_without_replaying_work() {
        let mut p = plan(vec![lane("csv", "Export", vec![task("fix", "Fix CSV", &[1])], vec![])]);
        p.requires_worker_reports = true;
        p.lanes[0].state = LaneState::Running as i32;
        p.lanes[0].chat_id = "chat".into();
        let worker = LaneFacts {
            worker: Some(pb::WorkerAttempt::default()),
            ..Default::default()
        };
        let (p, _) = step(p, &facts(vec![("csv", worker)]));
        let turn = |p: &pb::Plan, state: Turn| LaneFacts {
            prompt_id: awaited(p, &p.lanes[0]).expect("awaited").prompt_id,
            turn_id: if state == Turn::Ended { "worker".into() } else { String::new() },
            turn: state,
            ..Default::default()
        };
        let (again, reminder) = step(p.clone(), &facts(vec![("csv", turn(&p, Turn::Ended))]));
        assert!(matches!(&reminder[..],[Effect::SendPrompt{text,..}] if text.starts_with("Report only") && !text.contains("Fix CSV")));
        let (same, resent) = step(again.clone(), &resumed(vec![("csv", turn(&again, Turn::Unsent))]));
        assert_eq!((same, resent), (again.clone(), reminder));
        let (paused, effects) = step(again.clone(), &facts(vec![("csv", turn(&again, Turn::Ended))]));
        assert!(effects.is_empty());
        assert_eq!(paused.lanes[0].state(), LaneState::NeedsYou);
        assert_eq!(
            paused.lanes[0].tasks[0].attempt.as_ref().expect("assignment").outcome(),
            WorkerOutcome::Unconfirmed
        );
        assert_eq!(step(paused.clone(), &resumed(vec![])), (paused, Vec::new()));
    }

    #[test]
    fn e4801_changed_route_waits_without_sending_or_substituting() {
        let mut p = plan(vec![lane("csv", "Export", vec![task("fix", "Fix CSV", &[1])], vec![])]);
        p.requires_worker_reports = true;
        p.lanes[0].state = LaneState::Running as i32;
        p.lanes[0].chat_id = "chat".into();
        p.lanes[0].agent = "approved".into();
        let unavailable = LaneFacts {
            unavailable: Some("No access".into()),
            ..Default::default()
        };
        let (p, effects) = step(p, &resumed(vec![("csv", unavailable)]));
        assert!(effects.is_empty());
        assert_eq!(p.lanes[0].agent, "approved");
        assert_eq!(p.lanes[0].waits, "No access");
        assert_eq!(p.lanes[0].tasks[0].state(), TaskState::Waiting);
    }

    #[test]
    fn e4801_private_resolution_never_reaches_a_replaced_workspace() {
        let mut p = plan(vec![lane("csv", "Export", vec![task("fix", "Fix CSV", &[1])], vec![])]);
        p.requires_worker_reports = true;
        p.lanes[0].state = LaneState::Running as i32;
        p.lanes[0].chat_id = "chat".into();
        p.lanes[0].tasks[0].attempt = Some(pb::WorkerAttempt {
            prompt_id: "fresh".into(),
            has_resolution: true,
            workspace_created_ms: 1,
            ..Default::default()
        });
        let different = LaneFacts {
            worker: Some(pb::WorkerAttempt {
                workspace_created_ms: 2,
                ..Default::default()
            }),
            ..Default::default()
        };
        let (failed, effects) = step(p, &resumed(vec![("csv", different)]));
        assert_eq!(failed.lanes[0].state(), LaneState::Failed);
        assert!(!failed.lanes[0].tasks[0].attempt.as_ref().expect("kept").has_resolution);
        assert!(effects.iter().all(|effect| matches!(effect, Effect::Wake { .. })));
    }

    #[test]
    fn e4801_paused_lane_does_not_stop_an_independent_lane() {
        let mut lanes = vec![
            lane(
                "csv",
                "CSV",
                vec![task("fix", "Fix export", &[1]), task("example", "Update example", &[2])],
                vec![a_step(StepKind::Review, StepState::Waiting)],
            ),
            lane(
                "charts",
                "Dashboard",
                vec![task("chart", "Investigate", &[3]), task("test", "Verify", &[4])],
                vec![],
            ),
        ];
        for lane in &mut lanes {
            lane.state = LaneState::Running as i32;
            lane.chat_id = lane.lane_id.clone();
        }
        let mut p = plan(lanes);
        p.requires_worker_reports = true;
        let worker = LaneFacts {
            worker: Some(pb::WorkerAttempt::default()),
            ..Default::default()
        };
        let (mut p, effects) = step(p, &facts(vec![("csv", worker.clone()), ("charts", worker.clone())]));
        assert_eq!(effects.len(), 2);
        let settled = |lane: &mut pb::PlanLane, outcome: WorkerOutcome| {
            let attempt = lane.tasks[0].attempt.as_mut().expect("dispatched");
            attempt.turn_id = lane.chat_id.clone();
            attempt.report = Some(pb::WorkerReport {
                outcome: outcome as i32,
                summary: "Fixture".into(),
                ..Default::default()
            });
            LaneFacts {
                turn: Turn::Ended,
                turn_id: attempt.turn_id.clone(),
                prompt_id: attempt.prompt_id.clone(),
                ..worker.clone()
            }
        };
        let csv = settled(&mut p.lanes[0], WorkerOutcome::Partial);
        let charts = settled(&mut p.lanes[1], WorkerOutcome::Completed);
        let (p, effects) = step(p, &facts(vec![("csv", csv), ("charts", charts)]));
        assert_eq!(p.lanes[0].state(), LaneState::NeedsYou);
        assert_eq!(p.lanes[0].tasks[1].state(), TaskState::Waiting);
        assert_eq!(p.lanes[0].steps[0].state(), StepState::Waiting);
        assert!(matches!(&effects[..],[Effect::SendPrompt{lane_id,..}] if lane_id=="charts"));
    }
}
