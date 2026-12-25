//! Card E3004. The wakes of a thread, the questions of an agent that Chief
//! answers, and Chief's items on "Needs you" (CONTRACTS-30.md 5.3 and
//! sections 6 and 7).
//!
//! The lead wrote the signatures and the calls (card S3001):
//! `Engine::chief_tools` offers `tools()` to a thread, `Engine::chief_tool`
//! hands the three tools to `call`, `Engine::run` calls
//! `answer_chief_item`, `Engine::chief_wake` calls `added` after each line,
//! and `chief::start` calls `start`.
//!
//! One task is the sender (`run`). It reads the events of part 30 and turns
//! those of this card into lines for the thread that follows the workspace
//! (`chief_wake`). It sends the lines of a thread as one prompt of the
//! author `bastion`, `CHIEF_WAKE_QUIET` after the last line, once the
//! thread has no turn running and no prompt waiting. A line is one line of
//! text: an app counts the things of a wake by its lines (10.3 rule 4).
//!
//! A chat is read under its lock (`watch_session`), so a question or the
//! end of a turn is read as the chat holds it then, never half written.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, Weak};
use std::time::Instant;

use bastion_agent::decode::{AgentKind, capability};
use bastion_agent::hub::CallOutcome;
use bastion_agent::tools::{ChiefTool, Family, HubTool};
use bastion_core::EngineError;
use bastion_core::limits::{
    CHIEF_CHOICES_MAX, CHIEF_ITEMS_OPEN_MAX, CHIEF_TEXT_MAX_BYTES, CHIEF_WAKE_ANSWER_BYTES, CHIEF_WAKE_QUIET, EVENT_NAME_MAX_BYTES,
};
use bastion_core::text;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::chief::ChiefNoticeId;
use serde_json::{Value, json};
use tokio::sync::Notify;
use tokio::sync::broadcast::{self, error::RecvError};

use super::{
    AUTHOR_BASTION, ChiefEvent, FROM_CHIEF, answered, argument, hub_tool, is_question, level_of, list_argument, optional_argument, refused,
    unknown_id, where_line,
};
use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, Inner, failed, now_ms};
use crate::helpers::lock;

/// The choices of a `RESULT` (section 7 rule 2).
const RIGHT: &str = "right";
const WRONG: &str = "wrong";

/// What this card keeps in memory (`Inner::chief`).
#[derive(Default)]
pub(crate) struct State {
    /// What the sender holds beside the engine, which it holds weakly.
    shared: Arc<Shared>,
    /// One change of an item at a time (section 7 rules 1, 4 and 5). Held
    /// for store calls and a publish only, never across an `await`.
    items: Mutex<()>,
}

#[derive(Default)]
struct Shared {
    memory: Mutex<Memory>,
    /// Wakes the sender: a line came, or a test moved the clock.
    changed: Notify,
}

#[derive(Default)]
struct Memory {
    /// The threads that have lines, by their chat ID. An entry goes when
    /// the lines are taken (`taken`).
    threads: HashMap<String, Waits>,
    /// The chats of steered workspaces where the owner wrote since their
    /// last "turn ended" line, with their workspace (section 6).
    owner_wrote: HashMap<String, String>,
    /// The workspaces that a thread follows, with that thread, for rule 3:
    /// one that leaves "Chief steers" wakes its thread once. An entry goes
    /// when the workspace is published at another level, archived or gone.
    steered: HashMap<String, String>,
    /// The stage of each of those workspaces as it was seen last: a line
    /// says what a stage became, so it needs the stage of before.
    stages: HashMap<String, pb::WorkspaceStage>,
    /// `None`: the clock of the system. A test holds the clock and moves it.
    clock: Option<Instant>,
    /// The plans of the `PlanChanged` events that the sender read: a test
    /// sends one with an ID of its own, and so learns that every event
    /// before it was read.
    #[cfg(test)]
    marks: std::collections::HashSet<String>,
}

impl Memory {
    fn now(&self) -> Instant {
        self.clock.unwrap_or_else(Instant::now)
    }
}

/// The lines of one thread, for the sender.
struct Waits {
    /// When the last line came.
    last_line: Instant,
    /// When the sender looks at the thread next.
    look: Instant,
}

/// The three tools of 5.3 and section 7, in this order, each made with
/// `chief::hub_tool` and no read-only hint: `answer_question` (`chat`,
/// `request_id`, and `choice`, `text`, optional), `ask_owner` (`title`,
/// `body`, and `choices`, an optional list of at most `CHIEF_CHOICES_MAX`
/// labels, and `workspace`, optional), `report_result` (`workspace`,
/// `summary`).
pub(crate) fn tools() -> Vec<HubTool> {
    let text = |description: &str| json!({ "type": "string", "description": description });
    vec![
        hub_tool(
            ChiefTool::AnswerQuestion,
            "Answers, in the owner's place, a question that an agent asks in a chat of a workspace that you steer: a question to \
             the user, or the end of its plan mode. Never a permission to run a tool or a command: only the owner gives one. For \
             a question, give `choice` (the label of one of its choices, as its wake and read_chat print it), `text` (your own \
             answer), or both. For the end of a plan mode, `choice` is \"allow once\" (the agent goes on with its plan) or \
             \"deny\" with `text` (what to change). The owner reads every answer in the result of the workspace. When you cannot \
             know what he wants, ask him with ask_owner.",
            json!({
                "type": "object",
                "properties": {
                    "chat": text("The ID of the chat that asks."),
                    "request_id": text("The request_id of the question, as its wake or read_chat gives it."),
                    "choice": text("The label of one of the choices of the question."),
                    "text": text("Your answer in words, or what goes with the choice."),
                },
                "required": ["chat", "request_id"],
            }),
            false,
        ),
        hub_tool(
            ChiefTool::AskOwner,
            "Puts a question for the owner on \"Needs you\", on his Mac and his phone. You go on with your work; his answer \
             comes later as a message from Bastion. Use it rather than guess, and before anything that you may not decide alone.",
            json!({
                "type": "object",
                "properties": {
                    "title": text("The question in one line."),
                    "body": text("What the owner needs to know to answer."),
                    "choices": {
                        "type": "array",
                        "items": { "type": "string" },
                        "maxItems": CHIEF_CHOICES_MAX,
                        "description": "The labels of the answers to pick from. None: the owner answers in his own words.",
                    },
                    "workspace": text("The ID of the workspace that the question is about, when it is about one."),
                },
                "required": ["title", "body"],
            }),
            false,
        ),
        hub_tool(
            ChiefTool::ReportResult,
            "Brings the final result of a workspace that you steer to the owner, on \"Needs you\": your summary, and with it \
             the PR, what you decided for him there and the cost, which Bastion adds. He answers \"Looks right\" or \"Something \
             is wrong\" with a note; the answer comes as a message from Bastion. A second call for the same workspace replaces \
             the summary of the first.",
            json!({
                "type": "object",
                "properties": {
                    "workspace": text("The ID of the workspace."),
                    "summary": text("What was asked and what was done, in a few lines."),
                },
                "required": ["workspace", "summary"],
            }),
            false,
        ),
    ]
}

/// Runs one call of `tool` (one of `AnswerQuestion`, `AskOwner`,
/// `ReportResult`) of the thread `chat`.
///
/// `answer_question` answers a question that waits in a chat of a workspace
/// at "Chief steers": a question of the agent to the user or the end of a
/// plan mode, never a permission; the question in one line and the answer
/// are stored with `Store::add_decision`. `ask_owner` makes an item
/// `QUESTION`, `report_result` an item `RESULT` (section 7 rules 2 to 5),
/// both published with `publish_chief_item`; Chief goes on, and the answer
/// comes as a wake.
///
/// `None`: the call ended (`guard`), and the agent no longer waits.
pub(crate) async fn call(engine: &Engine, tool: ChiefTool, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
    // An end that came before the call ran: nothing is done for it.
    if guard.is_ended() {
        return None;
    }
    let outcome = match tool {
        ChiefTool::AnswerQuestion => answer_question(engine, &arguments).await,
        ChiefTool::AskOwner => ask_owner(engine, chat, &arguments),
        ChiefTool::ReportResult => report_result(engine, chat, &arguments),
        other => Err(format!("{} is no tool of this card.", other.name())),
    };
    match outcome {
        Ok(text) => answered(text),
        Err(text) => refused(text),
    }
}

/// A line was added to the lines that wait for the thread `thread_id`
/// (`Engine::chief_wake`). The sender takes them with `chief_wake_take` and
/// sends one prompt with the author `bastion` (`send_prompt_as`), once no
/// line came for `CHIEF_WAKE_QUIET` and the thread has no turn running and
/// no prompt waiting; a wake of a thread whose chat was removed is dropped
/// (section 6). It never waits: `chief_wake` is called under locks of the
/// cards.
pub(crate) fn added_locked(engine: &Engine, thread_id: &str) {
    let shared = &engine.inner.chief.wake.shared;
    let mut memory = lock(&shared.memory);
    let now = memory.now();
    let waits = Waits {
        last_line: now,
        look: now + CHIEF_WAKE_QUIET,
    };
    memory.threads.insert(thread_id.to_string(), waits);
}

/// Wakes the sender loop after `added_locked`.
pub(crate) fn notify(engine: &Engine) {
    engine.inner.chief.wake.shared.changed.notify_one();
}

/// The lines of `thread_id` were taken (`Engine::chief_wake_take`): the
/// sender keeps nothing of the thread.
pub(crate) fn taken(engine: &Engine, thread_id: &str) {
    lock(&engine.inner.chief.wake.shared.memory).threads.remove(thread_id);
}

/// True for the ID of a thread: a chat of the workspace of Chief's project
/// that the store holds. `Engine::chief_wake` keeps no line for another ID
/// (section 6 rule 2).
pub(crate) fn is_thread_id(engine: &Engine, thread_id: &str) -> bool {
    match engine.store(|s| s.chat(thread_id)) {
        Ok(Some(row)) => engine.is_thread(&pb::Chat {
            chat_id: row.chat_id,
            workspace_id: row.workspace_id,
            ..Default::default()
        }),
        Ok(None) => false,
        Err(error) => {
            tracing::error!(code = ?error.code, "a thread could not be read: its wake is dropped");
            false
        }
    }
}

/// Runs beside the engine from its start: it listens to `chief_events`
/// and adds the lines of the table of section 6 for the thread that each
/// row names (`chief_wake`), by its rules 1 to 4, and sends them.
pub(crate) fn start(engine: &Engine) {
    // Subscribed before the task runs: no event of the start is missed.
    let events = engine.chief_events();
    let (weak, shared) = (Arc::downgrade(&engine.inner), engine.inner.chief.wake.shared.clone());
    tokio::spawn(async move {
        // A panic ends the sender: the log says so, with its cause. No
        // thread is woken then until the engine starts again.
        if let Err(error) = tokio::spawn(run(weak.clone(), shared, events)).await
            && error.is_panic()
            && let Some(inner) = weak.upgrade()
        {
            Engine { inner }.task_panicked("the sender of Chief's wakes", error);
        }
    });
}

/// The sender: one task for the engine. It holds the engine weakly, so an
/// engine that is dropped ends it (its events close).
async fn run(engine: Weak<Inner>, shared: Arc<Shared>, mut events: broadcast::Receiver<ChiefEvent>) {
    match engine.upgrade() {
        Some(inner) => remember_steered(&Engine { inner }, &shared),
        None => return,
    }
    loop {
        let look = {
            let Some(inner) = engine.upgrade() else { return };
            let engine = Engine { inner };
            if engine.registry().is_shutting_down() || engine.chats_stopping() {
                return;
            }
            send_due(&engine, &shared).await;
            next_look(&shared)
        };
        let received = tokio::select! {
            received = events.recv() => Some(received),
            () = shared.changed.notified() => None,
            () = sleep_to(look) => None,
        };
        let Some(inner) = engine.upgrade() else { return };
        let engine = Engine { inner };
        match received {
            Some(Ok(event)) => on_event(&engine, &shared, event).await,
            // Not an error to drop: the state of now is read again.
            Some(Err(RecvError::Lagged(missed))) => resync(&engine, &shared, missed),
            Some(Err(RecvError::Closed)) => return,
            None => {}
        }
    }
}

/// When the sender looks at a thread next on the clock of the system.
/// `None`: no thread has lines, or a test holds the clock: then only a
/// line or a move of the clock wakes the sender.
fn next_look(shared: &Shared) -> Option<Instant> {
    let memory = lock(&shared.memory);
    match memory.clock {
        Some(_) => None,
        None => memory.threads.values().map(|waits| waits.look).min(),
    }
}

async fn sleep_to(look: Option<Instant>) {
    match look {
        Some(at) => tokio::time::sleep_until(at.into()).await,
        None => std::future::pending().await,
    }
}

/// Looks at each thread whose time came, in the order of their IDs.
async fn send_due(engine: &Engine, shared: &Shared) {
    let mut due: Vec<String> = {
        let memory = lock(&shared.memory);
        let now = memory.now();
        let due = memory.threads.iter().filter(|(_, waits)| waits.look <= now);
        due.map(|(thread_id, _)| thread_id.clone()).collect()
    };
    due.sort_unstable();
    for thread_id in due {
        look_at(engine, shared, &thread_id).await;
    }
}

/// Sends the lines of a thread as one prompt when the thread is free. One
/// that is busy is looked at again when its turn ends (`turn_ended`), and
/// after `CHIEF_WAKE_QUIET` in any case: a turn that ends at a usage limit
/// sends no event.
async fn look_at(engine: &Engine, shared: &Shared, thread_id: &str) {
    let chat = match chat_now(engine, thread_id).await {
        Ok(reset) => reset.chat.unwrap_or_default(),
        Err(error) => {
            // Rule 2: its chat was removed, or cannot take a prompt.
            let lines = engine.chief_wake_take(thread_id).len();
            tracing::info!(%error, thread = thread_id, lines, "a wake of a thread that is gone was dropped");
            return;
        }
    };
    if busy(&chat) {
        let mut memory = lock(&shared.memory);
        let again = memory.now() + CHIEF_WAKE_QUIET;
        if let Some(waits) = memory.threads.get_mut(thread_id) {
            waits.look = again;
        }
        return;
    }
    let (lines, source) = engine.chief_wake_batch(thread_id, true);
    if let Some(source) = source {
        super::recovery::deliver(engine, thread_id, source).await;
        return;
    }
    if lines.is_empty() {
        return;
    }
    let send = pb::SendPrompt {
        steer: false,
        chat_id: thread_id.to_string(),
        prompt_id: new_id(),
        blocks: vec![pb::PromptBlock {
            block: Some(Block::Text(lines.join("\n"))),
        }],
    };
    // A wake is not stored (rule 4): one that the thread did not take is
    // lost, and the thread learns the state from `overview`.
    if let Err(error) = engine.send_prompt_as(send, AUTHOR_BASTION).await {
        tracing::error!(%error, thread = thread_id, lines = lines.len(), "a wake could not be sent: its lines are lost");
    }
}

/// The chat as it is now, with its requests that wait: read under the lock
/// of the chat. `Err`: no such chat, or it cannot be read.
async fn chat_now(engine: &Engine, chat_id: &str) -> Result<pb::SessionReset, EngineError> {
    let subscription = engine.watch_session(chat_id, None, false).await?;
    // A first subscription always has its reset.
    subscription
        .reset
        .map(|(_, reset)| reset)
        .ok_or_else(|| EngineError::internal("the chat", "its state did not come"))
}

pub(super) fn busy(chat: &pb::Chat) -> bool {
    chat.queued > 0 || in_turn(chat) || matches!(chat.state(), pb::SessionState::Starting | pb::SessionState::LimitWait)
}

/// True while a turn of the chat runs or waits for an answer.
fn in_turn(chat: &pb::Chat) -> bool {
    use pb::SessionState as S;
    matches!(chat.state(), S::Running | S::RequiresAction | S::Compacting)
}

/// A workspace at "Chief steers" that a thread follows, with the name of
/// its project.
struct Steered {
    workspace: pb::Workspace,
    project: String,
}

impl Steered {
    /// "→ project / workspace / chat (chat ID)".
    fn chat(&self, chat: &pb::Chat) -> String {
        format!(
            "{} (chat {})",
            where_line(&self.project, &self.workspace.name, &chat.title),
            chat.chat_id
        )
    }
}

/// "→ project / workspace (workspace ID)".
fn workspace_place(project: &str, workspace: &pb::Workspace) -> String {
    format!(
        "{} (workspace {})",
        where_line(project, &workspace.name, ""),
        workspace.workspace_id
    )
}

/// The workspace when a thread follows it: it is at "Chief steers", it has
/// a thread, and it is not archived. Never Chief's own (rule 1: a thread
/// never wakes itself).
fn steered(engine: &Engine, workspace_id: &str) -> Option<Steered> {
    let read = engine.workspace(workspace_id).and_then(|workspace| {
        let project = engine.project(&workspace.project_id)?;
        Ok((workspace, project))
    });
    let (workspace, project) = match read {
        Ok(read) => read,
        Err(error) => {
            if error.code != ErrorCode::NotFound {
                tracing::error!(%error, workspace = workspace_id, "a workspace could not be read for a wake");
            }
            return None;
        }
    };
    let follows = level_of(&workspace) == pb::WorkspaceLevel::ChiefSteers
        && !workspace.chief_thread_id.is_empty()
        && crate::progress::has_progress_state(&workspace);
    (follows && !project.chief).then_some(Steered {
        workspace,
        project: project.name,
    })
}

/// Every workspace that a thread follows now, from the store.
fn all_steered(engine: &Engine) -> Vec<Steered> {
    let workspaces = match engine.store(|s| s.workspaces()) {
        Ok(workspaces) => workspaces,
        Err(error) => {
            tracing::error!(%error, "the workspaces could not be read for the wakes");
            return Vec::new();
        }
    };
    let at_level = workspaces
        .iter()
        .filter(|workspace| level_of(workspace) == pb::WorkspaceLevel::ChiefSteers);
    at_level.filter_map(|workspace| steered(engine, &workspace.workspace_id)).collect()
}

/// The workspaces that a thread follows when the sender starts, so that one
/// that the owner takes back after a restart still wakes its thread. Their
/// stages are not known yet: the first one that comes is seen first.
fn remember_steered(engine: &Engine, shared: &Shared) {
    let followed = all_steered(engine);
    let mut memory = lock(&shared.memory);
    for steered in followed {
        let workspace = steered.workspace;
        memory.steered.insert(workspace.workspace_id, workspace.chief_thread_id);
    }
}

async fn on_event(engine: &Engine, shared: &Shared, event: ChiefEvent) {
    match event {
        ChiefEvent::TurnEnded {
            chat_id,
            workspace_id,
            failed,
        } => turn_ended(engine, shared, &chat_id, &workspace_id, failed.as_deref()).await,
        ChiefEvent::QuestionAsked {
            chat_id,
            workspace_id,
            request_id,
        } => question_asked(engine, &chat_id, &workspace_id, &request_id).await,
        ChiefEvent::OwnerPrompt { chat_id, workspace_id } => {
            if steered(engine, &workspace_id).is_some() {
                lock(&shared.memory).owner_wrote.insert(chat_id, workspace_id);
            }
        }
        ChiefEvent::Progress { workspace_id } => progress_changed(engine, shared, &workspace_id),
        ChiefEvent::WorkspaceChanged { workspace_id } => workspace_changed(engine, shared, &workspace_id),
        // The line of an item is written where it is answered; the cards
        // of the actions and of the plans write their own.
        ChiefEvent::ItemAnswered { .. } | ChiefEvent::ActionEnded { .. } => {}
        ChiefEvent::PlanChanged { plan_id } => mark(shared, plan_id),
    }
}

/// Nothing: the cards of the plans write the lines of a plan.
#[cfg(not(test))]
fn mark(_: &Shared, _: String) {}

/// A test learns that the sender read its event (`Memory::marks`).
#[cfg(test)]
fn mark(shared: &Shared, plan_id: String) {
    lock(&shared.memory).marks.insert(plan_id);
}

/// A turn ended. Of a thread: the sender looks at it now. Of a chat of a
/// workspace at "Chief steers", with no prompt waiting: a line for its
/// thread, unless the workspace is a lane's of a running plan that has not
/// ended, or the runner prompted that turn in a lane's workspace (rule 1b).
async fn turn_ended(engine: &Engine, shared: &Shared, chat_id: &str, workspace_id: &str, failed: Option<&str>) {
    if let Some(waits) = lock(&shared.memory).threads.get_mut(chat_id) {
        waits.look = waits.last_line + CHIEF_WAKE_QUIET;
    }
    let Some(steered) = steered(engine, workspace_id) else {
        return;
    };
    // Rule 1b: the runner follows the workspace of a lane of a running plan
    // with no model, and wakes the thread itself. Read before any wait,
    // while the lane is as this turn left it.
    let plans = engine.store(|s| Ok([s.open_plans()?, s.plans(bastion_core::limits::PLANS_LIST_MAX)?].concat()));
    let plans = plans.unwrap_or_else(|error| {
        tracing::error!(%error, workspace = workspace_id, "the plans could not be read: the end of a turn wakes its thread");
        Vec::new()
    });
    let lanes: Vec<(&pb::Plan, &pb::PlanLane)> = plans
        .iter()
        .flat_map(|plan| plan.lanes.iter().map(move |lane| (plan, lane)))
        .filter(|(_, lane)| lane.workspace_id == workspace_id)
        .collect();
    let running = |(plan, lane): &(&pb::Plan, &pb::PlanLane)| plan.state() == pb::PlanState::Running && !super::run_step::ended(lane);
    if lanes.iter().any(running) {
        return;
    }
    let chat = match chat_now(engine, chat_id).await {
        Ok(reset) => reset.chat.unwrap_or_default(),
        Err(error) => {
            tracing::debug!(%error, chat = chat_id, "a chat whose turn ended is gone: no wake");
            return;
        }
    };
    if !ended_for_chief(&chat) {
        return;
    }
    // A turn that the runner prompted (author `bastion`) in a lane's
    // workspace is its own, also when its lane ended with it: the runner
    // may have stepped on this same event first, and it wakes the thread
    // for that end itself; a lane that was stopped, whoever stopped it knows.
    match ended_turn_owned(engine, &chat.chat_id, !lanes.is_empty()).await {
        Ok(true) => return,
        Ok(false) => {}
        Err(error) => {
            tracing::warn!(code = ?error.code, "the worker turn could not be identified, deferring to Chief recovery");
            return;
        }
    }
    let owner_wrote = lock(&shared.memory).owner_wrote.remove(chat_id).is_some();
    let answer = last_answer(engine, &chat).await;
    let progress = progress_of(engine, workspace_id);
    let line = turn_line(&steered.chat(&chat), failed, owner_wrote, progress.as_ref(), answer.as_deref());
    engine.chief_wake(&steered.workspace.chief_thread_id, &line);
}

/// Who wrote the prompt that started the newest turn of `chat_id`, read from
/// the turn's own `TurnStarted` event and the stored `chat_prompt` row so
/// cancelled queued prompts and turns larger than `READ_EVENTS_MAX_BYTES`
/// never obscure it.
async fn ended_turn_owned(engine: &Engine, chat_id: &str, lane: bool) -> Result<bool, EngineError> {
    let Some(newest) = engine.store(|s| s.newest_chat_turn(chat_id))? else {
        return Ok(false);
    };
    let read = pb::ReadEvents {
        chat_id: chat_id.to_string(),
        before_seq: newest.first_seq + 1,
    };
    let prompt_id = engine
        .read_events(read)
        .await?
        .events
        .into_iter()
        .find_map(|event| match event.body {
            Some(EventBody::TurnStarted(started)) if event.turn_id == newest.turn_id => Some(started.prompt_id),
            _ => None,
        });
    let Some(prompt_id) = prompt_id else {
        return Ok(false);
    };
    let chat_id = chat_id.to_owned();
    engine
        .store_blocking(move |engine| {
            engine.store(|s| {
                if lane && s.chat_prompt(&chat_id, &prompt_id)?.is_some_and(|row| row.author == AUTHOR_BASTION) {
                    return Ok(true);
                }
                // Direct assignments and their report-only prompts have their own
                // notice. A different turn in the same chat keeps the ordinary wake.
                let action_id = s.engine_value(&format!("chief.reminder.{prompt_id}"))?.unwrap_or(prompt_id);
                Ok(s.engine_value(&format!("chief.attempt.{action_id}"))?.is_some()
                    && s.chief_action(&action_id)?.is_some_and(|action| action.chat_id == chat_id))
            })
        })
        .await
}

/// True for a chat whose turn that ended is a line for Chief. Not one
/// where a prompt waits or a turn runs again: a prompt came since, and the
/// end of its turn is the one that counts. Not one that an agent started
/// with `run_agent`: the end of its turn is the answer of that tool, and
/// the agent that called it goes on.
fn ended_for_chief(chat: &pb::Chat) -> bool {
    chat.queued == 0 && !in_turn(chat) && chat.parent_chat_id.is_empty()
}

/// The line of a turn that ended (section 6): where, how it ended, the
/// stage, `next`, and the first `CHIEF_WAKE_ANSWER_BYTES` of the last
/// answer.
fn turn_line(
    place: &str,
    failed: Option<&str>,
    owner_wrote: bool,
    progress: Option<&pb::WorkspaceProgress>,
    answer: Option<&str>,
) -> String {
    let mut line = match failed {
        Some(why) => format!("{place}: the turn failed: {}.", sentence(why, EVENT_NAME_MAX_BYTES)),
        None => format!("{place}: the turn ended."),
    };
    if owner_wrote {
        line.push_str(" The owner wrote there.");
    }
    line.push_str(&progress.map(stage_words).unwrap_or_default());
    match answer.map(|answer| short(answer, CHIEF_WAKE_ANSWER_BYTES)) {
        Some(answer) if !answer.is_empty() => line.push_str(&format!(" Last answer: {answer}")),
        _ => line.push_str(" It gave no answer."),
    }
    line
}

/// " Stage: building; next: open the PR." Empty with no stage.
fn stage_words(progress: &pb::WorkspaceProgress) -> String {
    let Some(stage) = stage_name(progress.stage()) else {
        return String::new();
    };
    let next = sentence(&progress.next, EVENT_NAME_MAX_BYTES);
    match next.is_empty() {
        true => format!(" Stage: {stage}."),
        false => format!(" Stage: {stage}; {next}."),
    }
}

fn stage_name(stage: pb::WorkspaceStage) -> Option<&'static str> {
    use pb::WorkspaceStage as S;
    Some(match stage {
        S::Unspecified => return None,
        S::Idea => "idea",
        S::Building => "building",
        S::ReadyForPr => "ready for a PR",
        S::InReview => "in review",
        S::ReadyToMerge => "ready to merge",
        S::Merged => "merged",
        S::Closed => "closed",
    })
}

/// The text of the last answer of the turn of `chat` that ended last, from
/// its stored events. `None`: it gave none, or the events cannot be read.
async fn last_answer(engine: &Engine, chat: &pb::Chat) -> Option<String> {
    if chat.last_seq == 0 {
        return None;
    }
    let read = pb::ReadEvents {
        chat_id: chat.chat_id.clone(),
        before_seq: chat.last_seq + 1,
    };
    let events = match engine.read_events(read).await {
        Ok(list) => list.events,
        Err(error) => {
            tracing::warn!(%error, chat = %chat.chat_id, "the last answer of a chat could not be read for its wake");
            return None;
        }
    };
    // From the end of the last turn back to its start.
    let turn = events
        .iter()
        .rev()
        .skip_while(|event| !matches!(event.body, Some(EventBody::TurnCompleted(_))))
        .skip(1)
        .take_while(|event| !matches!(event.body, Some(EventBody::TurnStarted(_) | EventBody::TurnCompleted(_))));
    for event in turn {
        if let Some(EventBody::ItemCompleted(done)) = &event.body
            && let Some(item) = &done.item
            && item.kind() == pb::ItemKind::AssistantText
        {
            return Some(item.text.clone());
        }
    }
    None
}

/// The progress of a workspace as the host shows it now.
fn progress_of(engine: &Engine, workspace_id: &str) -> Option<pb::WorkspaceProgress> {
    let mut found = None;
    // A read under the lock of the snapshot, with no copy of the whole of
    // it: `None` publishes nothing.
    engine.registry().publish(|snapshot| {
        let mut all = snapshot.workspace_progress.iter();
        found = all.find(|progress| progress.workspace_id == workspace_id).cloned();
        None
    });
    found
}

/// An agent asked a question (never a permission) in a workspace at "Chief
/// steers": a line with the question, its choices and its `request_id`.
async fn question_asked(engine: &Engine, chat_id: &str, workspace_id: &str, request_id: &str) {
    let Some(steered) = steered(engine, workspace_id) else {
        return;
    };
    let reset = match chat_now(engine, chat_id).await {
        Ok(reset) => reset,
        Err(error) => {
            tracing::debug!(%error, chat = chat_id, "a chat that asked is gone: no wake");
            return;
        }
    };
    // Answered already: nothing to wake for.
    let Some(requested) = waiting(&reset, request_id) else {
        return;
    };
    let chat = reset.chat.clone().unwrap_or_default();
    let line = question_line(&steered.chat(&chat), request_id, &Asked::of(requested));
    engine.chief_wake(&steered.workspace.chief_thread_id, &line);
}

/// The request `request_id` among those that wait in a chat.
fn waiting<'a>(reset: &'a pb::SessionReset, request_id: &str) -> Option<&'a pb::ApprovalRequested> {
    reset.pending_approvals.iter().find_map(|event| match &event.body {
        Some(EventBody::ApprovalRequested(requested)) if requested.request_id == request_id => Some(requested),
        _ => None,
    })
}

/// One answer that a question offers: its label, as `read_chat` prints it
/// and as `answer_question` takes it, and what the request says of it.
#[derive(Debug, PartialEq)]
struct Choice {
    label: String,
    about: String,
}

/// A question of an agent that Chief may answer (5.3), read from its
/// request: a question to the user, or the end of a plan mode.
#[derive(Debug, PartialEq)]
struct Asked {
    /// The end of a plan mode: its plan on one line.
    plan: Option<String>,
    /// The end of a plan mode: the answers of the request (`options`), in
    /// its order, each with its words: "allow once", "deny".
    answers: Vec<(pb::ApprovalOption, Choice)>,
    /// Each question on one line, with the choices that it offers. Empty
    /// when the input of the request cannot be read (it was cut).
    questions: Vec<(String, Vec<Choice>)>,
    /// The title of the request, for a request with no question to read.
    title: String,
}

use crate::chief::read::option_words;

impl Asked {
    fn of(requested: &pb::ApprovalRequested) -> Asked {
        let input: Value = serde_json::from_str(&requested.input_json).unwrap_or(Value::Null);
        let title = short(&requested.title, EVENT_NAME_MAX_BYTES);
        let kind = Family::Claude.tool(&requested.tool_name).map(|tool| tool.kind);
        if kind == Some(pb::ToolKind::PlanExit) {
            let plan = short(input["plan"].as_str().unwrap_or_default(), CHIEF_WAKE_ANSWER_BYTES);
            let options = requested
                .options
                .iter()
                .filter_map(|option| pb::ApprovalOption::try_from(*option).ok());
            let answers = options.filter(|option| *option != pb::ApprovalOption::Unspecified).map(|option| {
                let about = match option {
                    pb::ApprovalOption::AllowOnce => "it goes on with its plan",
                    pb::ApprovalOption::Deny => "it keeps planning: say in text what to change",
                    _ => "",
                };
                let choice = Choice {
                    label: option_words(option).to_string(),
                    about: about.to_string(),
                };
                (option, choice)
            });
            return Asked {
                plan: Some(plan),
                answers: answers.collect(),
                questions: Vec::new(),
                title,
            };
        }
        let questions = input["questions"].as_array().map(Vec::as_slice).unwrap_or_default();
        let questions = questions.iter().map(|question| {
            let options = question["options"].as_array().map(Vec::as_slice).unwrap_or_default();
            let choices = options.iter().map(|option| Choice {
                label: one_line(option["label"].as_str().unwrap_or_default()),
                about: sentence(option["description"].as_str().unwrap_or_default(), EVENT_NAME_MAX_BYTES),
            });
            let words = short(question["question"].as_str().unwrap_or_default(), EVENT_NAME_MAX_BYTES);
            (words, choices.filter(|choice| !choice.label.is_empty()).collect())
        });
        Asked {
            plan: None,
            answers: Vec::new(),
            questions: questions.collect(),
            title,
        }
    }

    /// The question in one line, for the decision of the workspace (5.3).
    fn in_one_line(&self) -> String {
        let line = match &self.plan {
            Some(plan) if plan.is_empty() => "May it leave its plan mode?".to_string(),
            Some(plan) => format!("May it leave its plan mode with this plan? {plan}"),
            None if self.questions.is_empty() => self.title.clone(),
            None => {
                let words: Vec<&str> = self.questions.iter().map(|(words, _)| words.as_str()).collect();
                words.join(" / ")
            }
        };
        short(&line, EVENT_NAME_MAX_BYTES)
    }

    /// The label of every choice that `answer_question` takes for it.
    fn choices(&self) -> Vec<&str> {
        let of_plan = self.answers.iter().map(|(_, choice)| choice);
        let of_questions = self.questions.iter().flat_map(|(_, choices)| choices);
        of_plan.chain(of_questions).map(|choice| choice.label.as_str()).collect()
    }

    /// The label of the request that `given` names: compared with no
    /// space around it and with no case.
    fn choice(&self, given: &str) -> Option<&str> {
        let given = one_line(given).to_lowercase();
        self.choices().into_iter().find(|label| label.to_lowercase() == given)
    }

    /// The end of a plan mode: the answer of the request with this label.
    fn option_of(&self, label: &str) -> Option<pb::ApprovalOption> {
        let found = self.answers.iter().find(|(_, choice)| choice.label == label);
        found.map(|(option, _)| *option)
    }

    /// "Its choices: "Blue", "Red"." for the refusal of a choice.
    fn choices_words(&self) -> String {
        match self.choices() {
            choices if choices.is_empty() => "It has no choices: answer in text.".to_string(),
            choices => format!("Its choices: {}.", quoted(&choices)),
        }
    }
}

/// `"Blue", "Red"`.
fn quoted(labels: &[&str]) -> String {
    let labels: Vec<String> = labels.iter().map(|label| format!("\"{label}\"")).collect();
    labels.join(", ")
}

/// "Choices: "Blue" (As the logo), "Red"." for the line of a question: each
/// label as `answer_question` takes it, with what the request says of it.
fn choices_line<'a>(choices: impl Iterator<Item = &'a Choice>) -> String {
    let each = choices.map(|choice| match choice.about.is_empty() {
        true => format!("\"{}\"", choice.label),
        false => format!("\"{}\" ({})", choice.label, choice.about),
    });
    match each.collect::<Vec<_>>() {
        each if each.is_empty() => "It gives no choices.".to_string(),
        each => format!("Choices: {}.", each.join(", ")),
    }
}

/// The line of a question of an agent (section 6): the question, its
/// choices and its `request_id`, which comes first so that a long question
/// never cuts it off.
fn question_line(place: &str, request_id: &str, asked: &Asked) -> String {
    let how = "or ask the owner with ask_owner.";
    match (&asked.plan, asked.questions.as_slice()) {
        (Some(plan), _) => {
            let plan = match plan.is_empty() {
                true => String::new(),
                false => format!(" Its plan: {plan}"),
            };
            format!(
                "{place} asks to leave its plan mode, request_id {request_id}.{plan} {} Answer with answer_question, {how}",
                choices_line(asked.answers.iter().map(|(_, choice)| choice))
            )
        }
        (None, []) => format!(
            "{place} asks a question, request_id {request_id}: {}. Bastion could not read it: read_chat has it. Answer with the \
             text of answer_question, {how}",
            asked.title
        ),
        (None, [(words, choices)]) => format!(
            "{place} asks, request_id {request_id}: \"{words}\" {} Answer with answer_question, {how}",
            choices_line(choices.iter())
        ),
        (None, questions) => {
            let numbered: Vec<String> = questions
                .iter()
                .enumerate()
                .map(|(n, (words, choices))| format!("{}. \"{words}\" {}", n + 1, choices_line(choices.iter())))
                .collect();
            format!(
                "{place} asks {} questions, request_id {request_id}: {} Answer each one in the text of answer_question, {how}",
                questions.len(),
                numbered.join(" ")
            )
        }
    }
}

/// A `WorkspaceProgress` was published: a workspace that a thread follows
/// and whose stage became ready to merge, merged or closed wakes that
/// thread, unless the runner of a plan follows that stage (rule 1b).
fn progress_changed(engine: &Engine, shared: &Shared, workspace_id: &str) {
    use pb::WorkspaceStage as S;
    let steered = steered(engine, workspace_id);
    let progress = steered.as_ref().and_then(|_| progress_of(engine, workspace_id));
    let before = {
        let mut memory = lock(&shared.memory);
        match &progress {
            Some(progress) => memory.stages.insert(workspace_id.to_string(), progress.stage()),
            None => memory.stages.remove(workspace_id),
        }
    };
    // A stage that is seen first has no "before": it became nothing.
    let (Some(steered), Some(progress), Some(before)) = (steered, progress, before) else {
        return;
    };
    let stage = progress.stage();
    if stage == before || !matches!(stage, S::ReadyToMerge | S::Merged | S::Closed) {
        return;
    }
    // Rule 1b: the stage of the workspace of a lane of a running plan is the
    // runner's to follow, and so is the stage that ended a lane (merged, or
    // closed with its pull request), also when its plan ended with it: the
    // runner may have stepped on this same event already.
    let plans = engine.store(|s| Ok([s.open_plans()?, s.plans(bastion_core::limits::PLANS_LIST_MAX)?].concat()));
    let plans = plans.unwrap_or_else(|error| {
        tracing::error!(%error, workspace = workspace_id, "the plans could not be read: a stage wakes its thread");
        Vec::new()
    });
    let runners = |plan: &pb::Plan, lane: &pb::PlanLane| match lane.state() {
        pb::PlanLaneState::Merged => stage == S::Merged,
        pb::PlanLaneState::Failed => stage == S::Closed && !lane.pull_request_url.is_empty(),
        _ => plan.state() == pb::PlanState::Running && !super::run_step::ended(lane),
    };
    let lanes = plans.iter().flat_map(|plan| plan.lanes.iter().map(move |lane| (plan, lane)));
    if lanes
        .filter(|(_, lane)| lane.workspace_id == workspace_id)
        .any(|(plan, lane)| runners(plan, lane))
    {
        return;
    }
    let Some(name) = stage_name(stage) else { return };
    let line = format!(
        "{}: its stage is now {name}.",
        workspace_place(&steered.project, &steered.workspace)
    );
    engine.chief_wake(&steered.workspace.chief_thread_id, &line);
}

/// A `Workspace` was published. One that a thread begins to follow is
/// remembered with its stage of now. Rule 3: one that left "Chief steers"
/// wakes its thread once, and from then on nothing of it is a line
/// (`steered`).
fn workspace_changed(engine: &Engine, shared: &Shared, workspace_id: &str) {
    let now = steered(engine, workspace_id);
    let stage = now
        .as_ref()
        .and_then(|_| progress_of(engine, workspace_id))
        .map(|progress| progress.stage());
    let before = {
        let mut memory = lock(&shared.memory);
        match &now {
            Some(steered) => {
                let before = memory
                    .steered
                    .insert(workspace_id.to_string(), steered.workspace.chief_thread_id.clone());
                if let (None, Some(stage)) = (&before, stage) {
                    memory.stages.insert(workspace_id.to_string(), stage);
                }
                before
            }
            None => {
                memory.stages.remove(workspace_id);
                memory.owner_wrote.retain(|_, of| of != workspace_id);
                memory.steered.remove(workspace_id)
            }
        }
    };
    let (None, Some(thread_id)) = (now, before) else {
        return;
    };
    // It is followed no more. Archived, removed, or with no thread: nobody
    // took it back.
    let read = engine.workspace(workspace_id).and_then(|workspace| {
        let project = engine.project(&workspace.project_id)?;
        Ok((workspace, project.name))
    });
    let (workspace, project) = match read {
        Ok(read) => read,
        Err(error) => {
            if error.code != ErrorCode::NotFound {
                tracing::error!(%error, workspace = workspace_id, "a workspace could not be read for a wake");
            }
            return;
        }
    };
    if level_of(&workspace) == pb::WorkspaceLevel::ChiefSteers {
        return;
    }
    let line = format!(
        "{}: the owner took it back. He steers it now: you read it, and no longer act there.",
        workspace_place(&project, &workspace)
    );
    engine.chief_wake(&thread_id, &line);
}

/// The sender fell behind and events were dropped: the state of every
/// workspace that a thread follows is read again, and its thread gets one
/// line that says so. One that left "Chief steers" meanwhile wakes its
/// thread (rule 3). No stage is a change after this: the line of the state
/// has it.
fn resync(engine: &Engine, shared: &Shared, missed: u64) {
    tracing::warn!(
        missed,
        "events of Chief were missed: the workspaces that Chief steers are read again"
    );
    let followed = all_steered(engine);
    let known: Vec<String> = lock(&shared.memory).steered.keys().cloned().collect();
    for workspace_id in known {
        if !followed.iter().any(|steered| steered.workspace.workspace_id == workspace_id) {
            // As a `WorkspaceChanged` that was missed.
            workspace_changed(engine, shared, &workspace_id);
        }
    }
    for steered in followed {
        let id = &steered.workspace.workspace_id;
        let progress = progress_of(engine, id);
        {
            let mut memory = lock(&shared.memory);
            memory.steered.insert(id.clone(), steered.workspace.chief_thread_id.clone());
            match &progress {
                Some(progress) => memory.stages.insert(id.clone(), progress.stage()),
                None => memory.stages.remove(id),
            };
        }
        let line = format!(
            "{}: Bastion missed what happened here.{} Look at it with read_workspace: a turn may have ended, or an agent may ask.",
            workspace_place(&steered.project, &steered.workspace),
            progress.as_ref().map(stage_words).unwrap_or_default()
        );
        engine.chief_wake(&steered.workspace.chief_thread_id, &line);
    }
}

// ------------------------------------------------------------- the tools

/// `text` on one line: each run of spaces and line ends is one space.
fn one_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// `text` on one line, at most `max` bytes: a longer one is cut at a
/// character border and ends with "…".
fn short(text: &str, max: usize) -> String {
    const MORE: &str = "…";
    let line = one_line(text);
    match line.len() > max {
        true => format!("{}{MORE}", text::head(&line, max.saturating_sub(MORE.len()))),
        false => line,
    }
}

/// `short`, with no full stop at its end: the caller writes its own.
fn sentence(text: &str, max: usize) -> String {
    short(text, max).trim_end_matches('.').to_string()
}

/// The text of a tool error for an error of the engine.
fn trouble(error: EngineError) -> String {
    format!("Bastion could not do this: {}", error.message)
}

/// The text argument `name` of a call, at most `CHIEF_TEXT_MAX_BYTES`.
fn words<'a>(arguments: &'a Value, name: &str) -> Result<&'a str, String> {
    let given = argument(arguments, name)?;
    match given.len() > CHIEF_TEXT_MAX_BYTES {
        true => Err(format!("{name} is at most {CHIEF_TEXT_MAX_BYTES} bytes.")),
        false => Ok(given),
    }
}

/// The workspace of an argument, or the error text of an unknown ID.
fn workspace_of(engine: &Engine, workspace_id: &str) -> Result<pb::Workspace, String> {
    engine.workspace(workspace_id).map_err(|error| match error.code {
        ErrorCode::NotFound => unknown_id("workspace", workspace_id),
        _ => trouble(error),
    })
}

/// The refusal of `answer_question` in a workspace that is not at "Chief
/// steers".
const OWNER_ANSWERS: &str = "The owner steers this workspace: the questions of its agents are his to answer.";

/// `answer_question` (5.3). Each refusal has its sentence: a workspace not
/// at "Chief steers", a request that is gone, a permission, a choice that
/// the question does not have. The level is read again, and the answer
/// given, under the lock of `set_workspace_level` (section 3).
async fn answer_question(engine: &Engine, arguments: &Value) -> Result<String, String> {
    let (chat_id, request_id) = (argument(arguments, "chat")?, argument(arguments, "request_id")?);
    let choice = optional_argument(arguments, "choice")?
        .map(str::trim)
        .filter(|choice| !choice.is_empty());
    let said = optional_argument(arguments, "text")?.map(str::trim).filter(|said| !said.is_empty());
    if said.is_some_and(|said| said.len() > CHIEF_TEXT_MAX_BYTES) {
        return Err(format!("text is at most {CHIEF_TEXT_MAX_BYTES} bytes."));
    }
    let row = engine
        .store(|s| s.chat(chat_id))
        .map_err(trouble)?
        .ok_or_else(|| unknown_id("chat", chat_id))?;
    let workspace = workspace_of(engine, &row.workspace_id)?;
    if level_of(&workspace) != pb::WorkspaceLevel::ChiefSteers {
        return Err(OWNER_ANSWERS.to_string());
    }
    let gone = "This question is gone: it has its answer, or its turn ended.";
    let reset = chat_now(engine, chat_id).await.map_err(|error| match error.code {
        ErrorCode::NotFound => unknown_id("chat", chat_id),
        _ => trouble(error),
    })?;
    let requested = waiting(&reset, request_id).ok_or(gone)?;
    // As the chat reads its own journal: an agent entry that is gone is Claude's.
    let entry = engine.store(|s| s.agent(&row.agent)).map_err(trouble)?;
    let kind = entry
        .and_then(|agent| AgentKind::from_pb(agent.kind()))
        .unwrap_or(AgentKind::Claude);
    if !is_question(kind, &requested.tool_name) {
        return Err(format!(
            "This is a permission to use {}, not a question: only the owner gives it.",
            short(&requested.title, EVENT_NAME_MAX_BYTES)
        ));
    }
    let asked = Asked::of(requested);
    let choice = match choice {
        Some(given) => Some(asked.choice(given).ok_or_else(|| {
            format!(
                "\"{}\" is not a choice of this question. {}",
                short(given, EVENT_NAME_MAX_BYTES),
                asked.choices_words()
            )
        })?),
        None => None,
    };
    let answer = match (choice, said) {
        (Some(choice), Some(said)) => format!("{choice}. {said}"),
        (Some(choice), None) => choice.to_string(),
        (None, Some(said)) if asked.plan.is_none() => said.to_string(),
        (None, _) if asked.plan.is_some() => {
            return Err(format!(
                "Answer the end of a plan mode with one of its choices: {}.",
                quoted(&asked.choices())
            ));
        }
        (None, _) => return Err("Give a choice or a text.".to_string()),
    };
    // The answer of a question goes to the agent as the text of a refusal
    // of its question tool: that is how its owner answers it today. The
    // end of a plan mode takes the answer of the request that was chosen.
    let (decision, message, more) = match (choice.and_then(|label| asked.option_of(label)), said) {
        (None, _) => (
            pb::ApprovalOption::Deny,
            format!("{FROM_CHIEF}\n\nThe answer to your question: {answer}"),
            "",
        ),
        (Some(pb::ApprovalOption::Deny), None) => {
            let label = option_words(pb::ApprovalOption::Deny);
            return Err(format!("With \"{label}\", say in text what to change."));
        }
        (Some(pb::ApprovalOption::Deny), Some(said)) => (pb::ApprovalOption::Deny, format!("{FROM_CHIEF}\n\nKeep planning. {said}"), ""),
        (Some(option), None) => (option, String::new(), ""),
        (Some(option), Some(_)) => (
            option,
            String::new(),
            " Your text was not given to the agent: a plan that goes on takes none. Use send for it.",
        ),
    };
    let chat = reset.chat.clone().unwrap_or_default();
    if decision == pb::ApprovalOption::Deny && !chat.capabilities.iter().any(|name| name == capability::DENY_MESSAGE) {
        return Err("This agent takes no text with an answer: only the owner answers it.".to_string());
    }
    let answer_it = pb::AnswerApproval {
        chat_id: chat_id.to_string(),
        request_id: request_id.to_string(),
        decision: decision as i32,
        message,
        choice_id: String::new(),
    };
    {
        // Section 3 (card E3010): the level is read again under the lock of
        // `set_workspace_level`, and the answer goes under it too, so the
        // owner who takes the workspace back comes before both or after.
        let _level = engine.inner.chief.act.level_line().await;
        if level_of(&workspace_of(engine, &row.workspace_id)?) != pb::WorkspaceLevel::ChiefSteers {
            return Err(OWNER_ANSWERS.to_string());
        }
        if !engine.answer_approval_if_pending(answer_it).await.map_err(trouble)? {
            return Err(gone.to_string());
        }
    }
    let decision = pb::ChiefDecision {
        question: asked.in_one_line(),
        answer: answer.clone(),
        at_ms: now_ms(),
    };
    let project = engine
        .project(&workspace.project_id)
        .map(|project| project.name)
        .unwrap_or_default();
    let place = where_line(&project, &workspace.name, &chat.title);
    if let Err(error) = engine.store(|s| s.add_decision(&workspace.workspace_id, &decision)) {
        tracing::error!(%error, workspace = %workspace.workspace_id, "a decision of Chief could not be stored");
        return Err(format!(
            "The agent of {place} got your answer, but Bastion could not keep it for the result of the workspace: {}. Tell the \
             owner what you answered.",
            error.message
        ));
    }
    Ok(format!(
        "Answered {place}: {}. The owner reads it in the result of the workspace.{more}",
        sentence(&answer, EVENT_NAME_MAX_BYTES)
    ))
}

/// The error text of one item too many (section 7 rule 4).
fn no_room(open: &[pb::ChiefItem]) -> Result<(), String> {
    match open.len() >= CHIEF_ITEMS_OPEN_MAX {
        true => Err(format!(
            "Too many items wait for the owner: at most {CHIEF_ITEMS_OPEN_MAX}. Wait for his answers."
        )),
        false => Ok(()),
    }
}

/// `ask_owner` (section 7): an item `QUESTION` of the thread `thread`.
fn ask_owner(engine: &Engine, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
    let title = short(argument(arguments, "title")?, EVENT_NAME_MAX_BYTES);
    if title.is_empty() {
        return Err("title is needed: a text.".to_string());
    }
    let body = words(arguments, "body")?;
    let labels = list_argument(arguments, "choices")?;
    if labels.len() > CHIEF_CHOICES_MAX {
        return Err(format!("At most {CHIEF_CHOICES_MAX} choices."));
    }
    let mut choices: Vec<pb::ChiefChoice> = Vec::new();
    for label in labels {
        let label = short(&label, EVENT_NAME_MAX_BYTES);
        if label.is_empty() {
            return Err("A choice is a text that is not empty.".to_string());
        }
        if choices.iter().any(|choice| choice.label == label) {
            return Err(format!("Two choices are the same: \"{label}\"."));
        }
        choices.push(pb::ChiefChoice {
            choice_id: (choices.len() + 1).to_string(),
            label,
        });
    }
    let workspace_id = match optional_argument(arguments, "workspace")? {
        Some(workspace_id) => workspace_of(engine, workspace_id)?.workspace_id,
        None => String::new(),
    };
    let item = pb::ChiefItem {
        item_id: new_id(),
        thread_id: thread.chat_id.clone(),
        kind: pb::ChiefItemKind::Question as i32,
        workspace_id,
        title,
        body: body.to_string(),
        choices,
        created_ms: now_ms(),
        ..Default::default()
    };
    let _one = lock(&engine.inner.chief.wake.items);
    no_room(&engine.store(|s| s.open_items()).map_err(trouble)?)?;
    engine.publish_chief_item(&item).map_err(trouble)?;
    Ok(format!(
        "Asked the owner: \"{}\". It waits on \"Needs you\". Go on: his answer comes as a message from Bastion.",
        item.title
    ))
}

/// `report_result` (section 7): an item `RESULT` for a workspace at "Chief
/// steers", with the PR address of the workspace, what Chief decided there
/// and the cost. One open result for a workspace (rule 5): a second call
/// replaces the body of the first.
fn report_result(engine: &Engine, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
    let workspace = workspace_of(engine, argument(arguments, "workspace")?)?;
    let summary = words(arguments, "summary")?;
    if level_of(&workspace) != pb::WorkspaceLevel::ChiefSteers {
        return Err("The owner steers this workspace: a result is for a workspace that you steer.".to_string());
    }
    let id = workspace.workspace_id.clone();
    let project = engine.project(&workspace.project_id).map_err(trouble)?.name;
    let pull_request = progress_of(engine, &id)
        .and_then(|progress| progress.left.into_iter().find(|row| row.id == crate::progress::PR_OPEN))
        .map(|row| row.url)
        .unwrap_or_default();
    let (decisions, turns, first_action) = engine
        .store(|s| {
            let mut turns = 0;
            for chat in s.chats_of(&id)? {
                turns += s.newest_chat_turn(&chat.chat_id)?.map_or(0, |turn| turn.turn_no);
            }
            let first_action = s.actions_of_workspace(&id)?.first().map(|action| action.created_ms);
            Ok((s.decisions_of(&id)?, turns, first_action))
        })
        .map_err(trouble)?;
    let now = now_ms();
    let cost = cost_line(turns, first_action.map(|at| now.saturating_sub(at)));
    let place = workspace_place(&project, &workspace);

    let _one = lock(&engine.inner.chief.wake.items);
    let open = engine.store(|s| s.open_items()).map_err(trouble)?;
    let first = open
        .iter()
        .find(|item| item.kind() == pb::ChiefItemKind::Result && item.workspace_id == id);
    let item = match first {
        Some(first) => pb::ChiefItem {
            body: summary.to_string(),
            pull_request_url: pull_request,
            decisions,
            cost,
            ..first.clone()
        },
        None => {
            no_room(&open)?;
            let choice = |choice_id: &str, label: &str| pb::ChiefChoice {
                choice_id: choice_id.to_string(),
                label: label.to_string(),
            };
            pb::ChiefItem {
                item_id: new_id(),
                thread_id: thread.chat_id.clone(),
                kind: pb::ChiefItemKind::Result as i32,
                workspace_id: id.clone(),
                title: workspace.name.clone(),
                body: summary.to_string(),
                choices: vec![choice(RIGHT, "Looks right"), choice(WRONG, "Something is wrong")],
                pull_request_url: pull_request,
                decisions,
                cost,
                created_ms: now,
                ..Default::default()
            }
        }
    };
    engine.publish_chief_item(&item).map_err(trouble)?;
    let with = match item.decisions.len() {
        0 => item.cost.clone(),
        1 => format!("{}, 1 decision of yours", item.cost),
        count => format!("{}, {count} decisions of yours", item.cost),
    };
    Ok(match first {
        Some(_) => format!("Replaced the summary of the result of {place} that waits for the owner ({with})."),
        None => format!("The result of {place} waits for the owner on \"Needs you\" ({with}). His answer comes as a message from Bastion."),
    })
}

/// The cost of a result (section 7): the count of turns, and the time
/// since the first action of Chief in the workspace when there is one.
fn cost_line(turns: u32, since_ms: Option<u64>) -> String {
    let turns = match turns {
        1 => "1 turn".to_string(),
        count => format!("{count} turns"),
    };
    match since_ms {
        Some(ms) => format!("{turns} in {}", time_words(ms)),
        None => turns,
    }
}

/// "1 h 12 min", "12 min", "under a minute".
fn time_words(ms: u64) -> String {
    let minutes = ms / 60_000;
    match (minutes / 60, minutes % 60) {
        (0, 0) => "under a minute".to_string(),
        (0, minutes) => format!("{minutes} min"),
        (hours, 0) => format!("{hours} h"),
        (hours, minutes) => format!("{hours} h {minutes} min"),
    }
}

/// The line of an item that the owner answered (section 6): the title,
/// the choice and the note.
pub(super) fn answered_line(item: &pb::ChiefItem) -> String {
    let what = match item.kind() {
        pb::ChiefItemKind::Result => "the result of",
        pb::ChiefItemKind::Test => "the test",
        pb::ChiefItemKind::Question | pb::ChiefItemKind::Unspecified => "your question",
    };
    let about = match item.workspace_id.is_empty() {
        true => String::new(),
        false => format!(" (workspace {})", item.workspace_id),
    };
    let label = item.choices.iter().find(|choice| choice.choice_id == item.choice_id);
    let note = short(&item.note, CHIEF_WAKE_ANSWER_BYTES);
    let answer = match (label, note.is_empty()) {
        (Some(choice), true) => format!("{}.", sentence(&choice.label, EVENT_NAME_MAX_BYTES)),
        (Some(choice), false) => format!("{}. His note: {note}", sentence(&choice.label, EVENT_NAME_MAX_BYTES)),
        (None, _) => note,
    };
    format!("The owner answered {what} \"{}\"{about}: {answer}", item.title)
}

impl Engine {
    /// E4616. Hold the same lock as report replacement and legacy answers
    /// through publication, then deliver the wake outside both locks.
    pub(crate) async fn answer_current_chief_item(&self, request: pb::AnswerCurrentChiefItem) -> Result<pb::ChiefItem, EngineError> {
        let (Some(answer), Some(expected)) = (request.answer, request.expected_item) else {
            return Err(EngineError::invalid("A Chief item and answer are required."));
        };
        self.store_blocking(move |engine| {
            let (item, source) = {
                let _one = lock(&engine.inner.chief.wake.items);
                let items = engine.registry().host_snapshot().chief_items;
                let mut same_id = items.iter().filter(|item| item.item_id == expected.item_id);
                if same_id.next() != Some(&expected) || same_id.next().is_some() {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        "The Chief item has changed. Review it again.",
                    ));
                }
                // Capture the generation before committing. A recovery scan
                // may consume it as soon as the conditional write succeeds.
                let source = engine.store(|store| store.chief_answer_notice(&expected.item_id));
                let item = engine
                    .store(|store| store.answer_current_chief_item(expected, answer, now_ms()))
                    .map_err(|error| match error.code {
                        ErrorCode::InvalidArgument | ErrorCode::FailedPrecondition => error,
                        _ => EngineError::new(error.code, "The Chief answer could not be saved."),
                    })?;
                engine.publish_stored_chief_item(&item);
                (item, source)
            };
            engine.chief_item_answered(&item, source);
            Ok(item)
        })
        .await
    }

    /// `answer_chief_item` (section 7 rules 1 to 3): stores the choice and
    /// the note with `answered_ms`, publishes the item
    /// (`publish_chief_item`), sends `ChiefEvent::ItemAnswered` and wakes
    /// the thread of the item. An item that has its answer is
    /// `FAILED_PRECONDITION`; "wrong" of a `RESULT`, and a `QUESTION` with
    /// no choice, need a note. It answers the item as it is after.
    pub(crate) async fn answer_chief_item(&self, answer: pb::AnswerChiefItem) -> Result<pb::ChiefItem, EngineError> {
        self.store_blocking(move |engine| engine.answer_chief_item_blocking(answer)).await
    }

    fn answer_chief_item_blocking(&self, answer: pb::AnswerChiefItem) -> Result<pb::ChiefItem, EngineError> {
        let note = answer.note.trim();
        if note.len() > CHIEF_TEXT_MAX_BYTES {
            return Err(EngineError::invalid(format!("A note has at most {CHIEF_TEXT_MAX_BYTES} bytes.")));
        }
        let (item, source) = {
            let _one = lock(&self.inner.chief.wake.items);
            let item = self
                .store(|s| s.chief_item(&answer.item_id))?
                .ok_or_else(|| EngineError::not_found(format!("no item {}", text::head(&answer.item_id, EVENT_NAME_MAX_BYTES))))?;
            if item.answered_ms != 0 {
                return Err(failed(ErrorCode::FailedPrecondition, "This item has its answer already."));
            }
            let chosen = !answer.choice_id.is_empty();
            if chosen && !item.choices.iter().any(|choice| choice.choice_id == answer.choice_id) {
                return Err(EngineError::invalid("This item has no such choice."));
            }
            let needs = match item.kind() {
                // Rule 2.
                pb::ChiefItemKind::Result if !chosen => Some("Say whether it looks right or something is wrong."),
                pb::ChiefItemKind::Result if answer.choice_id == WRONG && note.is_empty() => Some("Say in a note what is wrong."),
                pb::ChiefItemKind::Test if !chosen => Some("Say whether it works."),
                // Rule 3.
                pb::ChiefItemKind::Question if item.choices.is_empty() && note.is_empty() => Some("Write your answer in a note."),
                pb::ChiefItemKind::Question if !chosen && note.is_empty() => Some("Pick a choice, or write your answer in a note."),
                _ => None,
            };
            if let Some(needs) = needs {
                return Err(EngineError::invalid(needs));
            }
            let item = pb::ChiefItem {
                choice_id: answer.choice_id.clone(),
                note: note.to_string(),
                // 0 is "open": an answer always has its time.
                answered_ms: now_ms().max(1),
                ..item
            };
            let source = self.store(|store| store.chief_answer_notice(&item.item_id));
            self.publish_chief_item(&item)?;
            (item, source)
        };
        self.chief_item_answered(&item, source);
        Ok(item)
    }

    fn chief_item_answered(&self, item: &pb::ChiefItem, source: Result<Option<ChiefNoticeId>, EngineError>) {
        self.chief_event(ChiefEvent::ItemAnswered {
            item_id: item.item_id.clone(),
        });
        // A legacy item has no marker and retains its transient wake.
        match source {
            Ok(source) => self.queue_chief_wake(&item.thread_id, &answered_line(item), source),
            Err(error) => tracing::error!(code = ?error.code, "Chief answer delivery needs reconciliation"),
        }
    }
}

#[cfg(test)]
impl Shared {
    /// A test holds the clock of the sender at now, or moves a clock that
    /// it holds forward by `by`. The sender then looks again.
    fn move_clock(&self, by: std::time::Duration) {
        {
            let mut memory = lock(&self.memory);
            memory.clock = Some(memory.now() + by);
        }
        self.changed.notify_one();
    }
}

#[cfg(test)]
impl Engine {
    /// The test of another card holds the clock of the sender: the lines
    /// that wait for a thread stay until the test takes them with
    /// `chief_wake_take`, and none is sent to the thread as a prompt. An
    /// engine that starts again has the clock of the system again.
    pub(crate) fn hold_chief_wakes(&self) {
        self.inner.chief.wake.shared.move_clock(std::time::Duration::ZERO);
    }
}

// The helpers of the acceptance tests, as the tests of `chief/tests.rs` and
// of `chats.rs` load them: one more copy, in the test build only.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../tests/common/mod.rs"]
mod world;

/// The tests of card E3004 (CONTRACTS-30.md section 12). They live in the
/// crate: they hold the clock of the sender, read the lines that wait, and
/// publish a workspace as `set_workspace_level` of card E3003 will. The
/// phone (section 7 rule 6) is in `tests/e3004_push.rs` and `push.rs`.
#[cfg(test)]
mod tests {
    use std::time::Duration;

    use bastion_core::limits::CHIEF_WAKE_LINES_MAX;
    use bastion_net::devices::CLI_DEVICE_ID;
    use bastion_protocol::pb::command::Body;
    use bastion_protocol::pb::command_result::Result as Outcome;
    use bastion_protocol::pb::host_event::Event;
    use bastion_store::ProjectRow;
    use bastion_term::registry::Caller;
    use pb::WorkspaceLevel::{ChiefDrafts, ChiefSteers, YouSteer};

    use super::world::claude_world::ClaudeWorld;
    use super::world::codex_world::{approvals, items, turn_completed};
    use super::world::engine_world::{EngineWorld, PATIENCE};
    use super::world::write;
    use super::*;
    use crate::chief::{AUTHOR_CHIEF, FROM_BASTION};
    use crate::engine::upsert;

    /// A stand-in `claude` for a thread and for a chat of a workspace. The
    /// first word of a prompt (after the line of its author) says what its
    /// turn does: `HOLD <name>` waits for the file `go-<name>`, `ASK` asks
    /// one question, `ASK2` two in one request, `PLAN` asks to leave its
    /// plan mode, `PERMISSION` asks to run a command, `FAIL` ends failed.
    /// Each answer to a request goes to `answers.jsonl`. Its last answer is
    /// "Done: " and the prompt.
    const AGENT: &str = r#"#!/usr/bin/env python3
import json, os, sys, time, uuid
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
usage = {"input_tokens": 1, "output_tokens": 1}
model_usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
session = str(uuid.uuid4())
turns = 0
COLOR = {"question": "Which color\nfor the button?", "header": "Color", "multiSelect": False, "options": [{"label": "Blue", "description": "As the logo."}, {"label": "Red", "description": "As the alerts."}]}
SIZE = {"question": "Which size?", "header": "Size", "multiSelect": False, "options": [{"label": "Small"}, {"label": "Large"}]}
def ask(tool, tool_input):
    request = "ask-%d-%d" % (os.getpid(), turns)
    emit({"type": "control_request", "request_id": request, "request": {"subtype": "can_use_tool", "tool_name": tool, "display_name": tool, "input": tool_input, "description": "", "tool_use_id": "toolu_" + request}})
    for answer in sys.stdin:
        got = json.loads(answer)
        if got.get("type") == "control_response":
            with open(at("answers.jsonl"), "a") as out:
                out.write(json.dumps(got["response"]) + "\n")
            return
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": []}}})
    elif got.get("type") == "user":
        turns += 1
        content = got["message"]["content"]
        text = content if isinstance(content, str) else "".join(block.get("text", "") for block in content)
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": []})
        words = text.split("\n\n", 1)[1] if text.startswith("From ") and "\n\n" in text else text
        order = words.split()
        verb = order[0] if order else ""
        if verb == "HOLD":
            with open(at("held-" + order[1]), "w") as out:
                out.write("1")
            deadline = time.time() + 120
            while time.time() < deadline and not os.path.exists(at("go-" + order[1])):
                time.sleep(0.02)
        elif verb == "ASK":
            ask("AskUserQuestion", {"questions": [COLOR]})
        elif verb == "ASK2":
            ask("AskUserQuestion", {"questions": [COLOR, SIZE]})
        elif verb == "PLAN":
            ask("ExitPlanMode", {"plan": "1. Make the button blue.\n2. Add a test."})
        elif verb == "PERMISSION":
            ask("Bash", {"command": "touch marker"})
        if verb == "FAIL":
            emit({"type": "result", "subtype": "success", "is_error": True, "result": "The model is overloaded.", "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
            continue
        message = "msg_%d_%d" % (os.getpid(), turns)
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "Done: " + words}], "usage": usage}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
"#;

    /// Chief's project and its one workspace, as `open_chief` of card E3001
    /// makes them: a plain folder `<root>/chief` with `chief` set.
    fn chief_home(w: &EngineWorld) -> pb::Workspace {
        let folder = w.top.join("root/chief");
        std::fs::create_dir_all(&folder).expect("Chief's folder");
        let store = w.store.lock().expect("lock");
        let project = ProjectRow {
            project_id: new_id(),
            name: "Chief".into(),
            organization_id: store.first_organization_id().expect("the organization"),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: folder.to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 9_000,
            chief: true,
        };
        store.insert_project(&project).expect("Chief's project");
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            project_id: project.project_id.clone(),
            name: "Chief".into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 9_000,
            ..Default::default()
        };
        store.insert_workspace(&workspace).expect("its workspace");
        workspace
    }

    fn prompt(chat_id: &str, words: &str) -> pb::SendPrompt {
        pb::SendPrompt {
            steer: false,
            chat_id: chat_id.to_string(),
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(Block::Text(words.to_string())),
            }],
        }
    }

    /// The prompts of the author `bastion` that a chat accepted.
    fn wake_prompts(events: &[pb::AgentEvent]) -> Vec<&pb::PromptEvent> {
        let prompts = events.iter().filter_map(|event| match &event.body {
            Some(EventBody::Prompt(prompt)) => Some(prompt),
            _ => None,
        });
        prompts
            .filter(|prompt| prompt.author == AUTHOR_BASTION && prompt.state() == pb::PromptState::Accepted)
            .collect()
    }

    /// The whole text of each wake that a chat was given, oldest first.
    fn wakes_in(events: &[pb::AgentEvent]) -> Vec<String> {
        let given = items(events);
        let mut texts = Vec::new();
        for prompt in wake_prompts(events) {
            let Some(item) = given.iter().find(|item| item.item_id == format!("prompt-{}", prompt.prompt_id)) else {
                continue;
            };
            let blocks = item.blocks.iter().filter_map(|block| match &block.block {
                Some(Block::Text(text)) => Some(text.as_str()),
                _ => None,
            });
            texts.push(blocks.collect::<String>());
        }
        texts
    }

    /// An engine with a git project `demo` and one workspace, Chief's
    /// project with one thread, the stand-in agent, and the clock of the
    /// sender held by the test.
    struct T {
        c: ClaudeWorld,
        home: pb::Workspace,
        thread: pb::Chat,
    }

    impl T {
        async fn new() -> T {
            let c = ClaudeWorld::new().await;
            write(&c.c.bin.join("claude"), &AGENT.replace("BIN_FOLDER", &c.c.bin.to_string_lossy()));
            let home = chief_home(&c.c.w);
            let thread = c.claude_chat_in(&home.workspace_id).await;
            let t = T { c, home, thread };
            t.advance(Duration::ZERO);
            t
        }

        fn engine(&self) -> &Engine {
            &self.c.c.w.engine
        }

        fn shared(&self) -> &Shared {
            &self.engine().inner.chief.wake.shared
        }

        /// Moves the clock of the sender, which the test holds.
        fn advance(&self, by: Duration) {
            self.shared().move_clock(by);
        }

        /// The workspace of `demo`, and its ID.
        fn workspace(&self) -> &pb::Workspace {
            &self.c.c.workspace
        }

        fn id(&self) -> &str {
            &self.workspace().workspace_id
        }

        /// "→ demo / <workspace> (workspace <ID>)".
        fn place(&self) -> String {
            workspace_place("demo", self.workspace())
        }

        /// "→ demo / <workspace> / <title> (chat <ID>)" of a chat of `demo`.
        fn chat_place(&self, chat_id: &str) -> String {
            let title = self.c.c.listed(chat_id).title;
            format!("{} (chat {chat_id})", where_line("demo", &self.workspace().name, &title))
        }

        /// The owner sets the level of a workspace, as `set_workspace_level`
        /// does: the store, then the workspace is published.
        fn level(&self, workspace_id: &str, level: pb::WorkspaceLevel, thread_id: &str) {
            {
                let store = self.c.c.w.store.lock().expect("lock");
                store.set_workspace_level(workspace_id, level).expect("the level");
                store.set_chief_thread(workspace_id, thread_id).expect("the thread");
            }
            self.engine().publish_workspace(&self.c.c.w.stored_workspace(workspace_id));
        }

        /// The workspace of `demo` at "Chief steers", followed by the thread.
        fn steer(&self) {
            self.level(self.id(), ChiefSteers, &self.thread.chat_id);
        }

        /// A second workspace of `demo` at "Chief steers" that only the
        /// store holds, so the loop of the progress leaves the progress
        /// that a test gives it alone.
        fn store_only_workspace(&self, name: &str) -> pb::Workspace {
            let workspace = pb::Workspace {
                workspace_id: new_id(),
                project_id: self.workspace().project_id.clone(),
                name: name.into(),
                state: pb::WorkspaceState::Ready as i32,
                created_ms: 9_500,
                ..Default::default()
            };
            let store = self.c.c.w.store.lock().expect("lock");
            store.insert_workspace(&workspace).expect("a workspace");
            store.set_workspace_level(&workspace.workspace_id, ChiefSteers).expect("the level");
            store
                .set_chief_thread(&workspace.workspace_id, &self.thread.chat_id)
                .expect("the thread");
            workspace
        }

        /// Puts a progress into the snapshot of the host and says so, as
        /// the loop of the progress does.
        fn progress(&self, progress: pb::WorkspaceProgress) {
            let workspace_id = progress.workspace_id.clone();
            self.engine().registry().publish(|snapshot| {
                upsert(&mut snapshot.workspace_progress, &progress, |old| old.workspace_id == workspace_id);
                None
            });
            self.engine().chief_event(ChiefEvent::Progress { workspace_id });
        }

        /// Waits until the sender read every event that was sent before,
        /// and looked at the threads once more after that: it reads the
        /// second mark only after the look that follows the first.
        async fn settled(&self) {
            for _ in 0..2 {
                let mark = new_id();
                self.engine().chief_event(ChiefEvent::PlanChanged { plan_id: mark.clone() });
                let deadline = Instant::now() + PATIENCE;
                while !lock(&self.shared().memory).marks.remove(&mark) {
                    assert!(Instant::now() < deadline, "the sender never read an event");
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
            }
        }

        /// The lines that wait for a thread now.
        fn waiting(&self, thread_id: &str) -> Vec<String> {
            let wakes = lock(&self.engine().inner.chief.wakes);
            let lines = wakes.get(thread_id).map(|waiting| waiting.lines.iter().cloned().collect());
            lines.unwrap_or_default()
        }

        /// The lines that wait for a thread, once `count` of them do.
        async fn lines(&self, thread_id: &str, count: usize) -> Vec<String> {
            let deadline = Instant::now() + PATIENCE;
            loop {
                let lines = self.waiting(thread_id);
                if lines.len() >= count {
                    assert_eq!(lines.len(), count, "{lines:#?}");
                    return lines;
                }
                assert!(
                    Instant::now() < deadline,
                    "never: {count} lines for the thread. They are: {lines:#?}"
                );
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }

        /// The wakes that a thread was given, once `count` of them were.
        async fn wakes(&self, thread_id: &str, count: usize) -> Vec<String> {
            let what = format!("{count} wakes");
            let events = self.c.c.wait(thread_id, &what, |events| wakes_in(events).len() >= count).await;
            wakes_in(&events)
        }

        /// How many wakes a thread accepted, after the sender settled.
        async fn wake_count(&self, thread_id: &str) -> usize {
            self.settled().await;
            wake_prompts(&self.c.c.events(thread_id).await).len()
        }

        /// A message of Chief to a chat.
        async fn chief_says(&self, chat_id: &str, words: &str) {
            let sent = self.engine().send_prompt_as(prompt(chat_id, words), AUTHOR_CHIEF).await;
            sent.expect("accepted");
        }

        /// The request that waits in a chat, once the chat asked `count`.
        async fn request(&self, chat_id: &str, count: usize) -> pb::ApprovalRequested {
            let asked = self.c.c.wait(chat_id, "a request", |events| approvals(events).len() >= count).await;
            approvals(&asked).swap_remove(count - 1)
        }

        /// Waits until `count` turns of a chat ended and the sender read it.
        async fn turns(&self, chat_id: &str, count: usize) {
            self.c.c.turns(chat_id, count).await;
            let idle = |chat: &pb::Chat| chat.state() == pb::SessionState::Idle && chat.queued == 0;
            self.c.c.wait_listed(chat_id, "the chat is idle", idle).await;
            self.settled().await;
        }

        /// The stand-in that holds its turn for `name` took it.
        async fn held(&self, name: &str) {
            let deadline = Instant::now() + PATIENCE;
            while !self.c.c.bin.join(format!("held-{name}")).exists() {
                assert!(Instant::now() < deadline, "no turn waits for {name}");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }

        fn go(&self, name: &str) {
            write(&self.c.c.bin.join(format!("go-{name}")), "1");
        }

        /// The answers to its requests that reached the stand-in, once
        /// `count` did: `response` of each `control_response`.
        async fn answers(&self, count: usize) -> Vec<Value> {
            let deadline = Instant::now() + PATIENCE;
            loop {
                let text = std::fs::read_to_string(self.c.c.bin.join("answers.jsonl")).unwrap_or_default();
                let answers: Vec<Value> = text.lines().map(|line| serde_json::from_str(line).expect("JSON")).collect();
                if answers.len() >= count {
                    return answers;
                }
                assert!(Instant::now() < deadline, "never: {count} answers reached the agent");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }

        /// One call of a hub tool from a chat: the reply of the hub.
        async fn hub(&self, chat_id: &str, name: &str, arguments: Value) -> Value {
            let caller = Caller {
                device_id: CLI_DEVICE_ID.to_string(),
                local: true,
                connection: 7,
                peer_pid: None,
            };
            let message = json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": name, "arguments": arguments}});
            let call = pb::HubCall {
                chat_id: chat_id.to_string(),
                message: message.to_string(),
            };
            let reply = self.engine().hub_call(call, &caller).await.expect("a reply").reply;
            serde_json::from_str(&reply).expect("JSON")
        }

        /// One call of a tool from the thread: its text, and whether it is
        /// an error.
        async fn tool(&self, name: &str, arguments: Value) -> (String, bool) {
            let reply = self.hub(&self.thread.chat_id, name, arguments).await;
            let text = reply["result"]["content"][0]["text"].as_str();
            let text = text.unwrap_or_else(|| panic!("no text in {reply}")).to_string();
            (text, reply["result"]["isError"].as_bool().expect("isError"))
        }

        /// A tool call that is refused: its sentence.
        async fn refusal(&self, name: &str, arguments: Value) -> String {
            let (text, is_error) = self.tool(name, arguments).await;
            assert!(is_error, "not refused: {text}");
            text
        }

        /// A tool call that is done: its answer.
        async fn done(&self, name: &str, arguments: Value) -> String {
            let (text, is_error) = self.tool(name, arguments).await;
            assert!(!is_error, "refused: {text}");
            text
        }

        /// The open items, as the snapshot of the host has them.
        fn open_items(&self) -> Vec<pb::ChiefItem> {
            self.c.c.w.registry.host_snapshot().chief_items
        }

        /// `answer_chief_item`, as an app sends it.
        async fn answer(&self, item_id: &str, choice_id: &str, note: &str) -> Result<pb::ChiefItem, pb::Error> {
            let answer = Body::AnswerChiefItem(pb::AnswerChiefItem {
                item_id: item_id.to_string(),
                choice_id: choice_id.to_string(),
                note: note.to_string(),
            });
            match self.c.c.w.run(answer).await {
                Ok(Outcome::ChiefItem(item)) => Ok(item),
                Ok(other) => panic!("answer_chief_item: {other:?}"),
                Err(error) => Err(error),
            }
        }

        /// An answer that is refused: its code and its sentence.
        async fn refused_answer(&self, item_id: &str, choice_id: &str, note: &str) -> (i32, String) {
            let error = self.answer(item_id, choice_id, note).await.expect_err("refused");
            (error.code, error.message)
        }

        fn decisions(&self, workspace_id: &str) -> Vec<(String, String)> {
            let store = self.c.c.w.store.lock().expect("lock");
            let decisions = store.decisions_of(workspace_id).expect("read");
            decisions.into_iter().map(|one| (one.question, one.answer)).collect()
        }
    }

    // --------------------------------------------------------- the words

    #[test]
    fn e3004_the_time_of_a_cost_reads_in_hours_and_minutes() {
        let minute = 60_000;
        assert_eq!(time_words(0), "under a minute");
        assert_eq!(time_words(minute - 1), "under a minute");
        assert_eq!(time_words(minute), "1 min");
        assert_eq!(time_words(12 * minute + 59_999), "12 min");
        assert_eq!(time_words(60 * minute), "1 h");
        assert_eq!(time_words(72 * minute), "1 h 12 min");
        assert_eq!(time_words((26 * 60 + 3) * minute), "26 h 3 min");
        assert_eq!(cost_line(14, Some(72 * minute)), "14 turns in 1 h 12 min");
        assert_eq!(cost_line(1, Some(12 * minute)), "1 turn in 12 min");
        assert_eq!(cost_line(0, Some(5)), "0 turns in under a minute");
        // Chief did nothing there yet: no time to count from.
        assert_eq!(cost_line(3, None), "3 turns");
    }

    fn request_of(tool: &str, input: Value) -> pb::ApprovalRequested {
        pb::ApprovalRequested {
            request_id: "r1".into(),
            tool_name: tool.into(),
            title: tool.into(),
            input_json: input.to_string(),
            // As the decoder of Claude gives them.
            options: vec![pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32],
            ..Default::default()
        }
    }

    fn choice_of(label: &str, about: &str) -> Choice {
        Choice {
            label: label.into(),
            about: about.into(),
        }
    }

    #[test]
    fn e3004_a_question_is_read_from_its_request() {
        let place = "→ demo / beijing / Fix the login (chat c1)";
        let how = "or ask the owner with ask_owner.";
        let color = json!({"question": "Which color\nfor the button?", "header": "Color", "options": [
            {"label": "Blue", "description": "As the logo."}, {"label": " Red "}, {"label": ""}, {"no": "label"}]});
        let size = json!({"question": "Which size?", "options": [{"label": "Small"}, {"label": "Large"}]});
        let name = json!({"question": "Which name?"});

        let one = Asked::of(&request_of("AskUserQuestion", json!({"questions": [color]})));
        assert_eq!(one.plan, None);
        let choices = vec![choice_of("Blue", "As the logo"), choice_of("Red", "")];
        assert_eq!(one.questions, [("Which color for the button?".to_string(), choices)]);
        assert!(one.answers.is_empty());
        assert_eq!(one.in_one_line(), "Which color for the button?");
        assert_eq!(one.choices(), ["Blue", "Red"]);
        // The label as it is printed, with no space around it and no case.
        assert_eq!((one.choice("Blue"), one.choice(" blue\n")), (Some("Blue"), Some("Blue")));
        assert_eq!((one.choice("RED"), one.choice("Green"), one.choice("")), (Some("Red"), None, None));
        assert_eq!(one.option_of("Blue"), None, "a question has no answer of a request");
        assert_eq!(one.choices_words(), "Its choices: \"Blue\", \"Red\".");
        assert_eq!(
            question_line(place, "r1", &one),
            format!(
                "{place} asks, request_id r1: \"Which color for the button?\" Choices: \"Blue\" (As the logo), \"Red\". Answer \
                 with answer_question, {how}"
            )
        );

        // Several questions in one request, and one that gives no choices.
        let three = Asked::of(&request_of("AskUserQuestion", json!({"questions": [color, size, name]})));
        assert_eq!(three.in_one_line(), "Which color for the button? / Which size? / Which name?");
        assert_eq!(three.choices(), ["Blue", "Red", "Small", "Large"]);
        assert_eq!(
            question_line(place, "r1", &three),
            format!(
                "{place} asks 3 questions, request_id r1: 1. \"Which color for the button?\" Choices: \"Blue\" (As the logo), \
                 \"Red\". 2. \"Which size?\" Choices: \"Small\", \"Large\". 3. \"Which name?\" It gives no choices. Answer each \
                 one in the text of answer_question, {how}"
            )
        );
        let open = Asked::of(&request_of("AskUserQuestion", json!({"questions": [name]})));
        assert_eq!(open.choices_words(), "It has no choices: answer in text.");
        assert!(question_line(place, "r1", &open).contains("request_id r1: \"Which name?\" It gives no choices. Answer with"));

        // The end of a plan mode: its plan on one line, and the answers of
        // its request in words, as `read_chat` prints them.
        let plan = Asked::of(&request_of(
            "ExitPlanMode",
            json!({"plan": "1. Make the button blue.\n2. Add a test."}),
        ));
        assert_eq!(plan.plan.as_deref(), Some("1. Make the button blue. 2. Add a test."));
        assert!(plan.questions.is_empty());
        assert_eq!(plan.choices(), ["allow once", "deny"]);
        assert_eq!(
            (plan.choice("Allow Once"), plan.choice(" DENY ")),
            (Some("allow once"), Some("deny"))
        );
        assert_eq!((plan.choice("yes"), plan.choice("allow")), (None, None));
        assert_eq!(plan.option_of("allow once"), Some(pb::ApprovalOption::AllowOnce));
        assert_eq!(plan.option_of("deny"), Some(pb::ApprovalOption::Deny));
        assert_eq!(plan.option_of("yes"), None);
        assert_eq!(plan.choices_words(), "Its choices: \"allow once\", \"deny\".");
        // The words of each answer, as `read_chat` prints them.
        for (option, words) in [
            (pb::ApprovalOption::AllowOnce, "allow once"),
            (pb::ApprovalOption::AllowSession, "allow for the session"),
            (pb::ApprovalOption::AllowAlways, "allow always"),
            (pb::ApprovalOption::Deny, "deny"),
            (pb::ApprovalOption::DenyAndStop, "deny and stop"),
        ] {
            assert_eq!(option_words(option), words);
        }
        assert_eq!(
            plan.in_one_line(),
            "May it leave its plan mode with this plan? 1. Make the button blue. 2. Add a test."
        );
        assert_eq!(
            question_line(place, "r1", &plan),
            format!(
                "{place} asks to leave its plan mode, request_id r1. Its plan: 1. Make the button blue. 2. Add a test. Choices: \
                 \"allow once\" (it goes on with its plan), \"deny\" (it keeps planning: say in text what to change). Answer \
                 with answer_question, {how}"
            )
        );
        let bare = Asked::of(&request_of("ExitPlanMode", json!({})));
        assert_eq!(bare.in_one_line(), "May it leave its plan mode?");
        assert!(question_line(place, "r1", &bare).contains("request_id r1. Choices: \"allow once\""));
        // A request offers what its `options` hold, and nothing more.
        let only_deny = pb::ApprovalRequested {
            options: vec![pb::ApprovalOption::Deny as i32, 99],
            ..request_of("ExitPlanMode", json!({}))
        };
        assert_eq!(Asked::of(&only_deny).choices(), ["deny"]);

        // An input that was cut cannot be read: the request is named, and a
        // text answers it.
        let cut = pb::ApprovalRequested {
            input_json: "{\"cut\":true".into(),
            input_cut: true,
            ..request_of("AskUserQuestion", json!({}))
        };
        let cut = Asked::of(&cut);
        assert!(cut.questions.is_empty() && cut.choices().is_empty());
        assert_eq!(cut.in_one_line(), "AskUserQuestion");
        let line = question_line(place, "r1", &cut);
        assert!(
            line.contains("asks a question, request_id r1: AskUserQuestion. Bastion could not read it"),
            "{line}"
        );

        // A long question is cut for the decision, at a character border.
        let long = json!({"question": "é".repeat(EVENT_NAME_MAX_BYTES), "options": []});
        let long = Asked::of(&request_of("AskUserQuestion", json!({"questions": [long]})));
        let line = long.in_one_line();
        assert!(line.len() <= EVENT_NAME_MAX_BYTES && line.ends_with('…'), "{}", line.len());
        // The request_id comes before the question: a cut never takes it.
        let line = question_line(place, "r1", &long);
        assert!(line.find("request_id r1").expect("the ID") < line.find('é').expect("the question"));
    }

    #[test]
    fn e3004_which_end_of_a_turn_is_a_line() {
        use pb::SessionState as S;
        let chat = |state: S, queued: u32, parent: &str| pb::Chat {
            state: state as i32,
            queued,
            parent_chat_id: parent.into(),
            ..Default::default()
        };
        // The chat is idle, or its process ended, and nothing waits.
        for state in [S::Idle, S::Exited, S::Starting, S::LimitWait, S::Unspecified] {
            assert!(ended_for_chief(&chat(state, 0, "")), "{state:?}");
        }
        // A prompt came since: it waits, or its turn runs.
        assert!(!ended_for_chief(&chat(S::Idle, 1, "")));
        for state in [S::Running, S::RequiresAction, S::Compacting] {
            assert!(!ended_for_chief(&chat(state, 0, "")), "{state:?}");
            assert!(in_turn(&chat(state, 0, "")));
        }
        // A chat that an agent started with `run_agent`: its end is the
        // answer of that tool, not news for Chief.
        assert!(!ended_for_chief(&chat(S::Idle, 0, "the-chat-that-called")));
    }

    #[test]
    fn e3004_the_line_of_a_turn_says_how_it_ended() {
        let place = "→ demo / beijing / Fix the login (chat c1)";
        let progress = |stage: pb::WorkspaceStage, next: &str| pb::WorkspaceProgress {
            stage: stage as i32,
            next: next.into(),
            ..Default::default()
        };
        let building = progress(pb::WorkspaceStage::Building, "next: open the PR");
        assert_eq!(
            turn_line(place, None, false, Some(&building), Some("I fixed it.\n\n- auth.ts\n- 2 tests\n")),
            format!("{place}: the turn ended. Stage: building; next: open the PR. Last answer: I fixed it. - auth.ts - 2 tests")
        );
        assert_eq!(
            turn_line(place, Some("it was interrupted"), true, Some(&building), None),
            format!(
                "{place}: the turn failed: it was interrupted. The owner wrote there. Stage: building; next: open the PR. It gave \
                 no answer."
            )
        );
        // The words of an agent end as they like: one full stop.
        assert_eq!(
            turn_line(place, Some("Not logged in.\nRun /login."), false, None, Some("  ")),
            format!("{place}: the turn failed: Not logged in. Run /login. It gave no answer.")
        );
        let merged = progress(pb::WorkspaceStage::Merged, "");
        assert_eq!(
            turn_line(place, None, true, Some(&merged), Some("Merged.")),
            format!("{place}: the turn ended. The owner wrote there. Stage: merged. Last answer: Merged.")
        );
        // A workspace with no stage yet.
        let none = progress(pb::WorkspaceStage::Unspecified, "next: wait");
        assert_eq!(
            turn_line(place, None, false, Some(&none), Some("ok")),
            format!("{place}: the turn ended. Last answer: ok")
        );
        for (stage, name) in [
            (pb::WorkspaceStage::Idea, "idea"),
            (pb::WorkspaceStage::Building, "building"),
            (pb::WorkspaceStage::ReadyForPr, "ready for a PR"),
            (pb::WorkspaceStage::InReview, "in review"),
            (pb::WorkspaceStage::ReadyToMerge, "ready to merge"),
            (pb::WorkspaceStage::Merged, "merged"),
            (pb::WorkspaceStage::Closed, "closed"),
        ] {
            assert_eq!(stage_words(&progress(stage, "")), format!(" Stage: {name}."));
        }

        // The first `CHIEF_WAKE_ANSWER_BYTES` of a long answer, on one line,
        // cut at a character border.
        let long = "né\n".repeat(CHIEF_WAKE_ANSWER_BYTES);
        let line = turn_line(place, None, false, None, Some(&long));
        let head = format!("{place}: the turn ended. Last answer: ");
        let answer = line.strip_prefix(&head).expect("the head");
        assert!(answer.len() <= CHIEF_WAKE_ANSWER_BYTES, "{}", answer.len());
        assert!(CHIEF_WAKE_ANSWER_BYTES - answer.len() < 4, "as much as fits: {}", answer.len());
        assert!(answer.starts_with("né né né ") && answer.ends_with('…'));
        assert!(!line.contains('\n'), "a line is one line");
    }

    #[test]
    fn e3004_the_line_of_an_item_that_the_owner_answered() {
        let choice = |choice_id: &str, label: &str| pb::ChiefChoice {
            choice_id: choice_id.into(),
            label: label.into(),
        };
        let question = pb::ChiefItem {
            kind: pb::ChiefItemKind::Question as i32,
            title: "Which color for the button?".into(),
            choices: vec![choice("1", "Blue"), choice("2", "Red")],
            choice_id: "2".into(),
            note: "As the\nalerts.".into(),
            answered_ms: 5,
            ..Default::default()
        };
        assert_eq!(
            answered_line(&question),
            "The owner answered your question \"Which color for the button?\": Red. His note: As the alerts."
        );
        let no_note = pb::ChiefItem {
            note: String::new(),
            workspace_id: "w1".into(),
            ..question.clone()
        };
        assert_eq!(
            answered_line(&no_note),
            "The owner answered your question \"Which color for the button?\" (workspace w1): Red."
        );
        let in_words = pb::ChiefItem {
            choice_id: String::new(),
            note: "Green.".into(),
            ..question.clone()
        };
        assert_eq!(
            answered_line(&in_words),
            "The owner answered your question \"Which color for the button?\": Green."
        );
        let result = pb::ChiefItem {
            kind: pb::ChiefItemKind::Result as i32,
            title: "beijing".into(),
            workspace_id: "w1".into(),
            choices: vec![choice(RIGHT, "Looks right"), choice(WRONG, "Something is wrong")],
            choice_id: WRONG.into(),
            note: "The logout is broken.".into(),
            ..Default::default()
        };
        assert_eq!(
            answered_line(&result),
            "The owner answered the result of \"beijing\" (workspace w1): Something is wrong. His note: The logout is broken."
        );
        let test = pb::ChiefItem {
            kind: pb::ChiefItemKind::Test as i32,
            title: "Test The button".into(),
            choices: vec![choice("works", "Works"), choice("does_not_work", "Does not work")],
            choice_id: "works".into(),
            ..Default::default()
        };
        assert_eq!(answered_line(&test), "The owner answered the test \"Test The button\": Works.");
    }

    // --------------------------------------------------- who gets the tools

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_thread_has_the_three_tools_and_no_other_chat_does() {
        let listed = tools();
        let names: Vec<&str> = listed.iter().map(|tool| tool.hub_name.as_str()).collect();
        assert_eq!(names, ["answer_question", "ask_owner", "report_result"]);
        for tool in &listed {
            assert!(tool.offered && !tool.asks && !tool.read_only, "{}", tool.hub_name);
            assert!(!tool.description.is_empty() && tool.input_schema["type"] == "object");
        }
        assert_eq!(listed[0].input_schema["required"], json!(["chat", "request_id"]));
        assert_eq!(listed[1].input_schema["required"], json!(["title", "body"]));
        assert_eq!(
            listed[1].input_schema["properties"]["choices"]["maxItems"],
            json!(CHIEF_CHOICES_MAX)
        );
        assert_eq!(listed[2].input_schema["required"], json!(["workspace", "summary"]));

        let t = T::new().await;
        // A thread has every tool of Chief (4.3 rule 3): these three among
        // them, each once, one after the other in this order.
        let offered = t.engine().chief_tools(&t.thread);
        let offered_names: Vec<&str> = offered.iter().map(|tool| tool.hub_name.as_str()).collect();
        let runs = offered.windows(listed.len()).filter(|run| *run == listed.as_slice());
        assert_eq!(runs.count(), 1, "{offered_names:?}");
        for name in &names {
            let count = offered_names.iter().filter(|offered| *offered == name).count();
            assert_eq!(count, 1, "{name} in {offered_names:?}");
        }
        // A chat of a workspace: a tool of Chief is an unknown tool there.
        let chat = t.c.claude_chat().await;
        assert!(t.engine().chief_tools(&chat).is_empty());
        let reply = t.hub(&chat.chat_id, "ask_owner", json!({"title": "Which?", "body": "x"})).await;
        assert_eq!(reply["error"]["message"].as_str(), Some("unknown tool ask_owner"));
        assert!(t.open_items().is_empty());
    }

    // ----------------------------------------- the table of section 6

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_turn_that_ends_wakes_the_thread_that_follows_its_workspace() {
        let t = T::new().await;
        let (thread, other) = (&t.thread.chat_id, t.c.claude_chat_in(&t.home.workspace_id).await);
        t.steer();
        // The stage of the workspace is on the host.
        t.engine().publish_progress_now(t.id()).await;
        let chat = t.c.claude_chat().await.chat_id;

        // A message of Chief there: its turn ends.
        t.chief_says(&chat, "Fix the login.\nThen stop.").await;
        let lines = t.lines(thread, 1).await;
        let place = t.chat_place(&chat);
        assert!(
            place.starts_with("→ demo / ") && place.contains(" / Fix the login. (chat "),
            "{place}"
        );
        assert!(lines[0].starts_with(&format!("{place}: the turn ended. Stage: ")), "{}", lines[0]);
        assert!(lines[0].ends_with(". Last answer: Done: Fix the login. Then stop."), "{}", lines[0]);
        assert!(
            !lines[0].contains('\n') && !lines[0].contains("The owner wrote there"),
            "{}",
            lines[0]
        );

        // The owner writes there: nobody is woken for that, and the next
        // line of that chat says it, once.
        t.c.c.send(&chat, "And the logout.").await;
        let lines = t.lines(thread, 2).await;
        let wrote = format!("{place}: the turn ended. The owner wrote there. Stage: ");
        assert!(lines[1].starts_with(&wrote), "{}", lines[1]);
        assert!(lines[1].ends_with(". Last answer: Done: And the logout."), "{}", lines[1]);
        t.chief_says(&chat, "Now the tests.").await;
        let lines = t.lines(thread, 3).await;
        assert!(lines[2].starts_with(&format!("{place}: the turn ended. Stage: ")), "{}", lines[2]);

        // A turn that failed says why.
        t.chief_says(&chat, "FAIL now").await;
        let lines = t.lines(thread, 4).await;
        let failed = format!("{place}: the turn failed: The model is overloaded. Stage: ");
        assert!(lines[3].starts_with(&failed), "{}", lines[3]);
        assert!(lines[3].ends_with(". It gave no answer."), "{}", lines[3]);

        // Nothing is sent inside the quiet time; after it, one prompt of the
        // author `bastion` with every line, oldest first, to that thread.
        t.advance(CHIEF_WAKE_QUIET - Duration::from_millis(1));
        assert_eq!(t.wake_count(thread).await, 0);
        t.advance(Duration::from_millis(1));
        let wakes = t.wakes(thread, 1).await;
        assert_eq!(wakes, [format!("{FROM_BASTION}\n\n{}", lines.join("\n"))]);
        println!("A WAKE OF THE TESTS:\n{}", wakes[0]);
        assert!(t.waiting(thread).is_empty());
        assert!(lock(&t.shared().memory).threads.is_empty());
        assert_eq!(t.wake_count(&other.chat_id).await, 0, "only the thread that follows the workspace");
        // The turn of the wake is a turn of the thread: it wakes nobody.
        t.turns(thread, 1).await;
        assert!(t.waiting(thread).is_empty() && t.waiting(&other.chat_id).is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_turn_with_a_prompt_that_waits_is_no_line() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        t.chief_says(&chat, "HOLD a").await;
        t.held("a").await;
        // An end that is told late, while the chat runs again: no line.
        t.engine().chief_event(ChiefEvent::TurnEnded {
            chat_id: chat.clone(),
            workspace_id: t.id().to_string(),
            failed: None,
        });
        t.settled().await;
        assert!(t.waiting(thread).is_empty());
        // A second message waits behind the turn: the end of the first turn
        // is no line, the end of the second is one.
        t.chief_says(&chat, "Second.").await;
        t.go("a");
        t.turns(&chat, 2).await;
        let lines = t.lines(thread, 1).await;
        assert!(lines[0].ends_with(". Last answer: Done: Second."), "{}", lines[0]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_question_of_an_agent_wakes_with_its_choices_and_its_request_id() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        let how = "Answer with answer_question, or ask the owner with ask_owner.";

        t.chief_says(&chat, "ASK the color").await;
        let asked = t.request(&chat, 1).await;
        let place = t.chat_place(&chat);
        assert_eq!(
            t.lines(thread, 1).await,
            [format!(
                "{place} asks, request_id {}: \"Which color for the button?\" Choices: \"Blue\" (As the logo), \"Red\" (As the alerts). {how}",
                asked.request_id
            )]
        );
        // The owner answers it himself: the turn goes on, and ends.
        t.c.c.answer(&chat, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
        t.turns(&chat, 1).await;
        let ended = format!("{place}: the turn ended.");
        assert!(t.lines(thread, 2).await[1].starts_with(&ended));

        // A permission to run a command stays the owner's: no line.
        t.chief_says(&chat, "PERMISSION").await;
        let permission = t.request(&chat, 2).await;
        assert_eq!(permission.tool_name, "Bash");
        t.settled().await;
        assert_eq!(t.waiting(thread).len(), 2);
        t.c.c.answer(&chat, &permission.request_id, pb::ApprovalOption::AllowOnce).await;
        t.turns(&chat, 2).await;
        t.lines(thread, 3).await;

        // The end of a plan mode is a question.
        t.chief_says(&chat, "PLAN").await;
        let plan = t.request(&chat, 3).await;
        assert_eq!(
            t.lines(thread, 4).await[3],
            format!(
                "{place} asks to leave its plan mode, request_id {}. Its plan: 1. Make the button blue. 2. Add a test. Choices: \
                 \"allow once\" (it goes on with its plan), \"deny\" (it keeps planning: say in text what to change). {how}",
                plan.request_id
            )
        );
        // Two questions in one request.
        t.c.c.answer(&chat, &plan.request_id, pb::ApprovalOption::AllowOnce).await;
        t.turns(&chat, 3).await;
        t.chief_says(&chat, "ASK2").await;
        let two = t.request(&chat, 4).await;
        assert_eq!(
            t.lines(thread, 6).await[5],
            format!(
                "{place} asks 2 questions, request_id {}: 1. \"Which color for the button?\" Choices: \"Blue\" (As the logo), \"Red\" (As the alerts). 2. \
                 \"Which size?\" Choices: \"Small\", \"Large\". Answer each one in the text of answer_question, or ask the owner \
                 with ask_owner.",
                two.request_id
            )
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_workspace_that_the_owner_steers_wakes_nobody() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let chat = t.c.claude_chat().await.chat_id;
        // "You steer", then "Chief drafts", then "Chief steers" with no thread.
        let levels = [(YouSteer, thread.as_str()), (ChiefDrafts, thread.as_str()), (ChiefSteers, "")];
        for (turn, (level, follower)) in levels.into_iter().enumerate() {
            t.level(t.id(), level, follower);
            t.c.c.send(&chat, "ASK the color").await;
            let request = t.request(&chat, turn + 1).await;
            t.settled().await;
            t.c.c.answer(&chat, &request.request_id, pb::ApprovalOption::AllowOnce).await;
            t.turns(&chat, turn + 1).await;
            assert!(t.waiting(thread).is_empty(), "{level:?}: {:?}", t.waiting(thread));
        }
        assert!(lock(&t.shared().memory).owner_wrote.is_empty(), "nothing is remembered for them");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_stage_that_became_ready_to_merge_merged_or_closed_wakes() {
        use pb::WorkspaceStage as S;
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let steered = t.store_only_workspace("oslo");
        let kept = t.store_only_workspace("rome");
        {
            let store = t.c.c.w.store.lock().expect("lock");
            store.set_workspace_level(&kept.workspace_id, YouSteer).expect("the level");
        }
        let stage = |workspace: &pb::Workspace, stage: S| {
            t.progress(pb::WorkspaceProgress {
                workspace_id: workspace.workspace_id.clone(),
                stage: stage as i32,
                next: "next: you merge".into(),
                ..Default::default()
            })
        };
        // The first stage that is seen became nothing; "in review" is not
        // one of the three; the same stage again is no change; a workspace
        // that the owner steers wakes nobody.
        for (workspace, to) in [
            (&steered, S::ReadyToMerge),
            (&steered, S::Building),
            (&steered, S::InReview),
            (&steered, S::ReadyToMerge),
            (&steered, S::ReadyToMerge),
            (&kept, S::Building),
            (&kept, S::Merged),
            (&steered, S::Merged),
            (&steered, S::Closed),
        ] {
            // An event holds no stage: the sender reads the one of now.
            stage(workspace, to);
            t.settled().await;
        }
        let place = workspace_place("demo", &steered);
        let mut expected = vec![
            format!("{place}: its stage is now ready to merge."),
            format!("{place}: its stage is now merged."),
            format!("{place}: its stage is now closed."),
        ];
        assert_eq!(t.waiting(thread), expected);
        assert!(!lock(&t.shared().memory).stages.contains_key(&kept.workspace_id));
        // The owner hands the other one over while it is "merged": that is
        // its stage of before, so "closed" after it is a change.
        {
            let store = t.c.c.w.store.lock().expect("lock");
            store.set_workspace_level(&kept.workspace_id, ChiefSteers).expect("the level");
        }
        t.engine().chief_event(ChiefEvent::WorkspaceChanged {
            workspace_id: kept.workspace_id.clone(),
        });
        t.settled().await;
        stage(&kept, S::Merged);
        t.settled().await;
        stage(&kept, S::Closed);
        t.settled().await;
        expected.push(format!("{}: its stage is now closed.", workspace_place("demo", &kept)));
        assert_eq!(t.waiting(thread), expected);
        // A progress that left the host: its stage is forgotten, and the
        // next one is seen first again.
        t.engine().registry().publish(|snapshot| {
            snapshot.workspace_progress.retain(|old| old.workspace_id != steered.workspace_id);
            None
        });
        t.engine().chief_event(ChiefEvent::Progress {
            workspace_id: steered.workspace_id.clone(),
        });
        t.settled().await;
        assert!(!lock(&t.shared().memory).stages.contains_key(&steered.workspace_id));
        stage(&steered, S::Merged);
        t.settled().await;
        assert_eq!(t.waiting(thread), expected, "seen first again: no line");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_workspace_that_leaves_chief_steers_wakes_its_thread_once() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        t.c.c.send(&chat, "One.").await;
        t.turns(&chat, 1).await;
        t.lines(thread, 1).await;
        // The owner writes there, then takes the workspace back while the
        // turn of his message runs.
        t.c.c.send(&chat, "HOLD a").await;
        t.held("a").await;
        t.level(t.id(), YouSteer, thread);
        let took = format!(
            "{}: the owner took it back. He steers it now: you read it, and no longer act there.",
            t.place()
        );
        assert_eq!(t.lines(thread, 2).await[1], took);
        // Then no more: not when it is published again, not for the turn
        // that ends there, not for a question.
        t.engine().publish_workspace(&t.c.c.w.stored_workspace(t.id()));
        t.go("a");
        t.turns(&chat, 2).await;
        t.c.c.send(&chat, "ASK the color").await;
        let asked = t.request(&chat, 1).await;
        t.settled().await;
        assert_eq!(t.waiting(thread).len(), 2);
        assert!(lock(&t.shared().memory).owner_wrote.is_empty(), "what was remembered of it is gone");
        // Handed over again: its lines come again.
        t.steer();
        t.c.c.answer(&chat, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
        t.turns(&chat, 3).await;
        let lines = t.lines(thread, 3).await;
        assert!(lines[2].contains(": the turn ended. "), "{}", lines[2]);
        // An archived workspace did not go back to the owner: no line.
        t.c.c.w.set_state(t.id(), pb::WorkspaceState::Archived);
        t.engine().publish_workspace(&t.c.c.w.stored_workspace(t.id()));
        t.settled().await;
        assert_eq!(t.waiting(thread).len(), 3);
        assert!(lock(&t.shared().memory).steered.is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_thread_never_wakes_itself() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let other = t.c.claude_chat_in(&t.home.workspace_id).await.chat_id;
        // What the engine refuses, written to the store all the same:
        // Chief's own workspace at "Chief steers", followed by a thread.
        t.level(&t.home.workspace_id, ChiefSteers, &other);
        t.c.c.send(thread, "Hello.").await;
        t.turns(thread, 1).await;
        t.c.c.send(thread, "ASK the color").await;
        let asked = t.request(thread, 1).await;
        t.settled().await;
        t.c.c.answer(thread, &asked.request_id, pb::ApprovalOption::AllowOnce).await;
        t.turns(thread, 2).await;
        t.level(&t.home.workspace_id, YouSteer, &other);
        t.settled().await;
        assert!(t.waiting(thread).is_empty() && t.waiting(&other).is_empty());
        assert!(lock(&t.shared().memory).owner_wrote.is_empty());
    }

    // ------------------------------------------------------- the sender

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_lines_inside_the_quiet_time_go_in_one_wake_and_later_ones_in_the_next() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let second = Duration::from_secs(1);
        assert_eq!(CHIEF_WAKE_QUIET, 3 * second);
        t.engine().chief_wake(thread, "one");
        t.advance(2 * second);
        t.engine().chief_wake(thread, "two");
        // 4 s after the first line, 2 s after the last: still quiet time.
        t.advance(2 * second);
        assert_eq!(t.wake_count(thread).await, 0);
        assert_eq!(t.waiting(thread), ["one", "two"]);
        t.advance(second);
        assert_eq!(t.wakes(thread, 1).await, [format!("{FROM_BASTION}\n\none\ntwo")]);
        t.turns(thread, 1).await;

        // A line after that is a wake of its own, after its own quiet time.
        t.engine().chief_wake(thread, "three");
        t.advance(CHIEF_WAKE_QUIET - Duration::from_millis(1));
        assert_eq!(t.wake_count(thread).await, 1);
        t.advance(Duration::from_millis(1));
        assert_eq!(t.wakes(thread, 2).await[1], format!("{FROM_BASTION}\n\nthree"));
        // Each thread has its own lines and its own time.
        let other = t.c.claude_chat_in(&t.home.workspace_id).await.chat_id;
        t.turns(thread, 2).await;
        t.engine().chief_wake(thread, "four");
        t.advance(2 * second);
        t.engine().chief_wake(&other, "five");
        t.advance(second);
        assert_eq!(t.wakes(thread, 3).await[2], format!("{FROM_BASTION}\n\nfour"));
        assert_eq!(t.wake_count(&other).await, 0);
        t.advance(2 * second);
        assert_eq!(t.wakes(&other, 1).await, [format!("{FROM_BASTION}\n\nfive")]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_no_wake_while_the_turn_of_the_thread_runs_then_one() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        t.c.c.send(thread, "HOLD a").await;
        t.held("a").await;
        t.engine().chief_wake(thread, "one");
        t.engine().chief_wake(thread, "two");
        // The quiet time passed, and much more: the lines wait for the turn.
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wake_count(thread).await, 0);
        t.advance(CHIEF_WAKE_QUIET * 20);
        assert_eq!(t.wake_count(thread).await, 0);
        assert_eq!(t.waiting(thread), ["one", "two"]);
        // A prompt of the owner waits behind the turn: the wake comes after
        // the turn of that prompt, never between the two.
        t.c.c.send(thread, "And this.").await;
        t.go("a");
        let wakes = t.wakes(thread, 1).await;
        assert_eq!(wakes, [format!("{FROM_BASTION}\n\none\ntwo")]);
        let events = t.c.c.events(thread).await;
        let wake = wake_prompts(&events)[0].prompt_id.clone();
        let accepted = events.iter().position(|event| match &event.body {
            Some(EventBody::Prompt(prompt)) => prompt.prompt_id == wake,
            _ => false,
        });
        let before = &events[..accepted.expect("the wake")];
        assert_eq!(before.iter().filter(|event| turn_completed(event).is_some()).count(), 2);
        // One wake, and nothing waits.
        t.turns(thread, 3).await;
        assert_eq!(t.wake_count(thread).await, 1);
        assert!(t.waiting(thread).is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_at_most_50_lines_wait_and_the_first_line_counts_the_dropped() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        t.c.c.send(thread, "HOLD a").await;
        t.held("a").await;
        let lines: Vec<String> = (1..=CHIEF_WAKE_LINES_MAX + 3).map(|n| format!("line {n}")).collect();
        for line in &lines {
            t.engine().chief_wake(thread, line);
        }
        assert_eq!(t.waiting(thread), lines[3..]);
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wake_count(thread).await, 0);
        t.go("a");
        let wakes = t.wakes(thread, 1).await;
        let got: Vec<&str> = wakes[0].lines().collect();
        assert_eq!(got.len(), 2 + 1 + CHIEF_WAKE_LINES_MAX);
        assert_eq!(got[..3], [FROM_BASTION, "", "… 3 earlier events dropped"]);
        assert_eq!(got[3..], lines[3..]);

        // The lines of a thread as they are taken: in their order, once,
        // each thread its own; 50 wait whole; the count starts again.
        t.turns(thread, 2).await;
        let other = t.c.claude_chat_in(&t.home.workspace_id).await.chat_id;
        let engine = t.engine();
        assert!(engine.chief_wake_take(thread).is_empty());
        engine.chief_wake(thread, "one");
        engine.chief_wake(&other, "of another thread");
        engine.chief_wake(thread, "two");
        assert_eq!(engine.chief_wake_take(thread), ["one", "two"]);
        assert!(engine.chief_wake_take(thread).is_empty(), "taken once");
        assert_eq!(engine.chief_wake_take(&other), ["of another thread"]);
        for line in &lines[..CHIEF_WAKE_LINES_MAX] {
            engine.chief_wake(thread, line);
        }
        assert_eq!(engine.chief_wake_take(thread), lines[..CHIEF_WAKE_LINES_MAX]);
        for line in &lines[..CHIEF_WAKE_LINES_MAX + 1] {
            engine.chief_wake(thread, line);
        }
        let taken = engine.chief_wake_take(thread);
        assert_eq!(taken[0], "… 1 earlier event dropped");
        assert_eq!(taken[1..], lines[1..CHIEF_WAKE_LINES_MAX + 1]);
        engine.chief_wake(thread, "after");
        assert_eq!(engine.chief_wake_take(thread), ["after"]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_wake_for_an_id_that_is_no_thread_is_dropped() {
        let t = T::new().await;
        let chat = t.c.claude_chat().await.chat_id;
        let none = |t: &T| lock(&t.engine().inner.chief.wakes).is_empty() && lock(&t.shared().memory).threads.is_empty();
        // An ID that is no chat, an ID of no form at all, a chat of a
        // workspace, the workspace of Chief itself: nothing is kept.
        let (unknown, long) = (new_id(), "x".repeat(100_000));
        let ids = [
            unknown.as_str(),
            "",
            "thread",
            long.as_str(),
            chat.as_str(),
            t.home.workspace_id.as_str(),
        ];
        for id in ids {
            for n in 0..3 {
                t.engine().chief_wake(id, &format!("line {n}"));
            }
            assert!(none(&t), "{}", text::head(id, 40));
            assert!(t.engine().chief_wake_take(id).is_empty());
        }
        // A thread: its line is kept.
        t.engine().chief_wake(&t.thread.chat_id, "one");
        assert_eq!(t.waiting(&t.thread.chat_id), ["one"]);
        assert_eq!(lock(&t.shared().memory).threads.len(), 1);
        assert!(is_thread_id(t.engine(), &t.thread.chat_id) && !is_thread_id(t.engine(), &chat));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_long_line_is_cut_at_a_character_border() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let most = CHIEF_WAKE_ANSWER_BYTES + 1_024;
        let whole = "é".repeat(most / 2);
        assert_eq!(whole.len(), most);
        t.engine().chief_wake(thread, &whole);
        t.engine().chief_wake(thread, &format!("a{whole}"));
        t.engine().chief_wake(thread, &"é".repeat(100_000));
        let kept = t.engine().chief_wake_take(thread);
        assert_eq!(kept.len(), 3);
        assert_eq!(kept[0], whole, "at the limit it is whole");
        for cut in &kept[1..] {
            assert!(cut.len() <= most, "{}", cut.len());
            assert!(most - cut.len() < 'é'.len_utf8(), "as much as fits is kept: {}", cut.len());
            let head = cut.strip_suffix(" … cut").expect("it says that it was cut");
            assert!(head.trim_start_matches('a').chars().all(|c| c == 'é'), "cut at a character border");
            assert!(!cut.contains('\n'), "a line is one line");
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_no_entry_is_left_after_a_take_and_after_a_chat_is_removed() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let entries = |t: &T| {
            let wakes = lock(&t.engine().inner.chief.wakes).len();
            (wakes, lock(&t.shared().memory).threads.len())
        };
        t.engine().chief_wake(thread, "one");
        assert_eq!(entries(&t), (1, 1));
        assert_eq!(t.engine().chief_wake_take(thread), ["one"]);
        assert_eq!(entries(&t), (0, 0));
        assert!(t.engine().chief_wake_take(thread).is_empty());
        // A wake that was sent leaves none either.
        t.engine().chief_wake(thread, "two");
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wakes(thread, 1).await, [format!("{FROM_BASTION}\n\ntwo")]);
        t.turns(thread, 1).await;
        assert_eq!(entries(&t), (0, 0));

        // Lines wait, and the chat of the thread is removed, as
        // `delete_workspace` removes the chats of a workspace: rule 2.
        t.engine().chief_wake(thread, "three");
        assert_eq!(entries(&t), (1, 1));
        t.c.c.stop_chat(thread).await;
        {
            let store = t.c.c.w.store.lock().expect("lock");
            let removed = store.delete_workspace_rows(&t.home.workspace_id, "none", now_ms());
            removed.expect("removed");
        }
        t.engine().forget_chats_of(&t.home.workspace_id);
        t.advance(CHIEF_WAKE_QUIET);
        t.settled().await;
        assert_eq!(entries(&t), (0, 0), "the sender dropped the wake of a thread that is gone");
        // And a line that comes for it later is not kept.
        t.engine().chief_wake(thread, "four");
        assert_eq!(entries(&t), (0, 0));
    }

    /// The event of a question is sent after the chat keeps the question
    /// (`record_parsed` of `chats.rs`). The two sends are less than a
    /// microsecond apart, so no listener on another thread can land between
    /// them: this test holds what a listener relies on, and the order
    /// itself is read in `record_parsed`.
    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_question_is_kept_before_its_event_arrives() {
        let t = T::new().await;
        let chat = t.c.claude_chat().await.chat_id;
        let mut events = t.engine().chief_events();
        // The stream of the chat, from now.
        let subscription = t.engine().watch_session(&chat, None, false).await.expect("subscribed");
        let mut session = subscription.events;
        t.c.c.send(&chat, "ASK the color").await;
        let request_id = loop {
            let event = tokio::time::timeout(PATIENCE, events.recv()).await.expect("an event");
            if let ChiefEvent::QuestionAsked { chat_id, request_id, .. } = event.expect("the events") {
                assert_eq!(chat_id, chat);
                break request_id;
            }
        };
        // The moment the event arrives, with no wait: the question is on
        // the stream of its chat already, as a stored event.
        let mut found = None;
        while let Ok(event) = session.try_recv() {
            if let Some(EventBody::ApprovalRequested(requested)) = &event.body
                && requested.request_id == request_id
            {
                found = Some(event.seq);
            }
        }
        let seq = found.expect("the event of the question came before the question was kept");
        assert!(seq > 0, "a stored event");
        // A listener that reads the chat under its lock finds the request
        // that waits, and `read_events` holds it.
        let reset = chat_now(t.engine(), &chat).await.expect("the chat");
        let waits = waiting(&reset, &request_id).expect("the request waits");
        assert_eq!(waits.tool_name, "AskUserQuestion");
        let last = reset.chat.as_ref().expect("the chat").last_seq;
        assert!(last >= seq);
        let read = pb::ReadEvents {
            chat_id: chat.clone(),
            before_seq: last + 1,
        };
        let stored = t.engine().read_events(read).await.expect("the events");
        assert!(approvals(&stored.events).iter().any(|asked| asked.request_id == request_id));
        t.c.c.answer(&chat, &request_id, pb::ApprovalOption::AllowOnce).await;
        t.c.c.turns(&chat, 1).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_sender_that_fell_behind_reads_the_state_again() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let (stays, left) = (t.store_only_workspace("oslo"), t.store_only_workspace("rome"));
        let changed = |workspace: &pb::Workspace| {
            t.engine().chief_event(ChiefEvent::WorkspaceChanged {
                workspace_id: workspace.workspace_id.clone(),
            })
        };
        changed(&stays);
        changed(&left);
        t.settled().await;
        // While events are missed: the owner takes one workspace back, and
        // the stage of the other becomes ready to merge.
        {
            let store = t.c.c.w.store.lock().expect("lock");
            store.set_workspace_level(&left.workspace_id, YouSteer).expect("the level");
        }
        let ready = pb::WorkspaceProgress {
            workspace_id: stays.workspace_id.clone(),
            stage: pb::WorkspaceStage::ReadyToMerge as i32,
            next: "next: you merge".into(),
            ..Default::default()
        };
        t.engine().registry().publish(|snapshot| {
            upsert(&mut snapshot.workspace_progress, &ready, |old| {
                old.workspace_id == ready.workspace_id
            });
            None
        });
        resync(t.engine(), t.shared(), 7);
        assert_eq!(
            t.waiting(thread),
            [
                format!(
                    "{}: the owner took it back. He steers it now: you read it, and no longer act there.",
                    workspace_place("demo", &left)
                ),
                format!(
                    "{}: Bastion missed what happened here. Stage: ready to merge; next: you merge. Look at it with \
                     read_workspace: a turn may have ended, or an agent may ask.",
                    workspace_place("demo", &stays)
                ),
            ]
        );
        {
            let memory = lock(&t.shared().memory);
            assert_eq!(memory.steered.keys().collect::<Vec<_>>(), [&stays.workspace_id]);
            assert_eq!(memory.stages.get(&stays.workspace_id), Some(&pb::WorkspaceStage::ReadyToMerge));
            assert_eq!(memory.stages.len(), 1);
        }
        // The stage that the line of the state told is no change after it.
        t.progress(ready);
        t.settled().await;
        assert_eq!(t.waiting(thread).len(), 2);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_a_wake_is_not_kept_over_a_restart_of_the_engine() {
        let mut t = T::new().await;
        let thread = t.thread.chat_id.clone();
        t.steer();
        t.engine().chief_wake(&thread, "one");
        let asked = t
            .done("ask_owner", json!({"title": "Which color?", "body": "For the button."}))
            .await;
        assert!(asked.starts_with("Asked the owner"));
        assert_eq!(t.waiting(&thread), ["one"]);
        t.c.c.w.restart(true).await;
        t.advance(Duration::ZERO);
        // Rule 4: the lines are gone, and no wake comes for them.
        assert!(t.waiting(&thread).is_empty());
        t.advance(CHIEF_WAKE_QUIET * 2);
        assert_eq!(t.wake_count(&thread).await, 0);
        // What is stored goes on: the item is open, and the workspace is
        // known as steered, so taking it back wakes the thread.
        assert_eq!(t.open_items().len(), 1);
        t.level(t.id(), YouSteer, &thread);
        let lines = t.lines(&thread, 1).await;
        assert!(lines[0].contains(": the owner took it back."), "{}", lines[0]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4802_a_restart_after_the_checked_write_delivers_one_answer_and_no_progress() -> Result<(), EngineError> {
        let mut t = T::new().await;
        let thread = t.thread.chat_id.clone();
        t.done("ask_owner", json!({"title":"Keep headers?","body":"CSV"})).await;
        let item = t.open_items().remove(0);
        let answer = pb::AnswerChiefItem {
            item_id: item.item_id.clone(),
            note: "Keep them".into(),
            ..Default::default()
        };
        // Stop exactly between the durable conditional update and publication.
        let expected = t
            .engine()
            .store_blocking(move |engine| engine.store(|store| store.answer_current_chief_item(item, answer, now_ms())))
            .await?;
        t.engine().chief_wake(&thread, "routine activity");
        t.c.c.w.restart(true).await;
        t.advance(Duration::ZERO);
        let line = answered_line(&expected);
        assert_eq!(t.lines(&thread, 1).await, std::slice::from_ref(&line));
        // The live signal racing with recovery cannot enqueue another send.
        let source = t.engine().store(|store| store.chief_answer_notice(&expected.item_id));
        t.engine().chief_item_answered(&expected, source);
        assert_eq!(t.waiting(&thread).len(), 1);
        for _ in 0..=bastion_core::limits::CHIEF_WAKE_LINES_MAX {
            t.engine().chief_wake(&thread, "ordinary");
        }
        assert!(t.waiting(&thread).contains(&line));
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wakes(&thread, 1).await, [format!("{FROM_BASTION}\n\n{line}")]);
        t.turns(&thread, 1).await;
        t.c.c.w.restart(true).await;
        t.advance(Duration::ZERO);
        super::super::recovery::reconcile(t.engine()).await?;
        t.advance(CHIEF_WAKE_QUIET);
        assert!(t.waiting(&thread).is_empty());
        assert_eq!(t.wake_count(&thread).await, 1);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4802_frozen_answer_waits_for_the_owner_turn_and_keeps_its_prompt_id() -> Result<(), EngineError> {
        let mut t = T::new().await;
        let thread = t.thread.chat_id.clone();
        t.done("ask_owner", json!({"title":"Headers?", "body":"CSV"})).await;
        let answer = t
            .engine()
            .answer_chief_item(pb::AnswerChiefItem {
                item_id: t.open_items().remove(0).item_id,
                note: "Yes".into(),
                ..Default::default()
            })
            .await?;
        let line = answered_line(&answer);
        let id = t.engine().store(|store| {
            let id = store
                .chief_answer_notice(&answer.item_id)?
                .ok_or_else(|| bastion_store::StoreError::NotFound("frozen answer".into()))?;
            store.freeze_chief_notice(&id, &line)?;
            Ok(id)
        })?;
        t.c.c.w.restart(true).await;
        t.advance(Duration::ZERO);
        t.c.c.send(&thread, "HOLD waiting").await;
        t.held("waiting").await;
        assert_eq!(t.lines(&thread, 1).await, std::slice::from_ref(&line));
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wake_count(&thread).await, 0);
        t.go("waiting");
        assert_eq!(t.wakes(&thread, 1).await, [format!("{FROM_BASTION}\n\n{line}")]);
        t.turns(&thread, 2).await;
        let events = t.c.c.events(&thread).await;
        let wakes = wake_prompts(&events);
        assert_eq!(wakes.len(), 1);
        assert_eq!(wakes[0].prompt_id, id.prompt_id);
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4802_an_accepted_or_cancelled_prompt_is_never_dispatched() -> Result<(), EngineError> {
        let t = T::new().await;
        let thread = t.thread.chat_id.clone();
        t.done("ask_owner", json!({"title":"Keep headers?","body":"CSV"})).await;
        let item = t.open_items().remove(0);
        let answer = pb::AnswerChiefItem {
            item_id: item.item_id.clone(),
            note: "Keep them".into(),
            ..Default::default()
        };
        let id = t.engine().store(|store| {
            store.answer_current_chief_item(item, answer, now_ms())?;
            let id = store
                .chief_notice_ids()?
                .pop()
                .ok_or_else(|| bastion_store::StoreError::NotFound("pending answer".into()))?;
            store.insert_chat_prompt(&bastion_store::ChatPromptRow {
                chat_id: thread.clone(),
                prompt_id: id.prompt_id.clone(),
                state: pb::PromptState::Accepted,
                author: AUTHOR_BASTION.into(),
                offset: 0,
                segment: 1,
                accepted_ms: now_ms(),
            })?;
            Ok(id)
        })?;
        super::super::recovery::reconcile(t.engine()).await?;
        assert!(t.waiting(&thread).is_empty());
        // An acknowledgement without the matching journal turn is
        // unconfirmed. It neither clears the marker nor starts a retry.
        t.engine()
            .store(|s| s.set_chat_prompt_state(&thread, &id.prompt_id, pb::PromptState::Delivered))?;
        super::super::recovery::reconcile(t.engine()).await?;
        assert_eq!(t.engine().store(|s| s.chief_notice_ids())?.len(), 1);
        assert!(t.waiting(&thread).is_empty());
        t.engine()
            .store(|s| s.set_chat_prompt_state(&thread, &id.prompt_id, pb::PromptState::Cancelled))?;
        super::super::recovery::reconcile(t.engine()).await?;
        assert!(t.engine().store(|s| s.chief_notice_ids())?.is_empty());
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wake_count(&thread).await, 0);
        Ok(())
    }

    // ------------------------------------------------- answer_question

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_chief_answers_a_question_and_the_answer_is_kept_for_the_result() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        t.chief_says(&chat, "ASK the color").await;
        let asked = t.request(&chat, 1).await;
        t.lines(thread, 1).await;
        let answer = json!({"chat": chat, "request_id": asked.request_id, "choice": "blue", "text": "As the logo."});
        let place = where_line("demo", &t.workspace().name, "ASK the color");
        assert_eq!(
            t.done("answer_question", answer.clone()).await,
            format!("Answered {place}: Blue. As the logo. The owner reads it in the result of the workspace.")
        );
        // The agent got it as the answer of its question, from Chief.
        let got = t.answers(1).await;
        assert_eq!(got[0]["request_id"].as_str(), Some(asked.request_id.as_str()));
        assert_eq!(
            got[0]["response"],
            json!({"behavior": "deny", "message": format!("{FROM_CHIEF}\n\nThe answer to your question: Blue. As the logo.")})
        );
        // Its turn goes on and ends: the thread hears it.
        t.turns(&chat, 1).await;
        assert!(t.lines(thread, 2).await[1].contains(": the turn ended. "));
        // The decision of the workspace: the question in one line, the answer.
        let decision = ("Which color for the button?".to_string(), "Blue. As the logo.".to_string());
        assert_eq!(t.decisions(t.id()), std::slice::from_ref(&decision));
        // A second answer: the question is gone, and nothing is added.
        assert_eq!(
            t.refusal("answer_question", answer).await,
            "This question is gone: it has its answer, or its turn ended."
        );

        // Two questions in one request: a text answers each.
        t.chief_says(&chat, "ASK2").await;
        let two = t.request(&chat, 2).await;
        let answer = json!({"chat": chat, "request_id": two.request_id, "text": "1: Red. 2: Small."});
        t.done("answer_question", answer).await;
        let told = format!("{FROM_CHIEF}\n\nThe answer to your question: 1: Red. 2: Small.");
        assert_eq!(t.answers(2).await[1]["response"]["message"].as_str(), Some(told.as_str()));
        t.turns(&chat, 2).await;
        let second = (
            "Which color for the button? / Which size?".to_string(),
            "1: Red. 2: Small.".to_string(),
        );
        assert_eq!(t.decisions(t.id()), [decision.clone(), second.clone()]);

        // The next result shows what Chief decided there, oldest first.
        t.done("report_result", json!({"workspace": t.id(), "summary": "The button is blue."}))
            .await;
        let item = t.open_items().remove(0);
        let shown: Vec<(String, String)> = item
            .decisions
            .iter()
            .map(|one| (one.question.clone(), one.answer.clone()))
            .collect();
        assert_eq!(shown, [decision, second]);
        assert!(item.decisions.iter().all(|one| one.at_ms > 0));
        assert!(item.decisions[0].at_ms <= item.decisions[1].at_ms);
    }

    /// Card E3010 (section 3): `answer_question` reads the level again under
    /// the lock of `set_workspace_level`, and answers under it. The owner
    /// who takes the workspace back while the answer waits for that lock
    /// wins: the agent gets no answer of Chief. Once he gives it back, Chief
    /// answers.
    #[tokio::test(flavor = "multi_thread")]
    async fn e3010_answer_question_racing_a_level_change() {
        let t = &T::new().await;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        t.chief_says(&chat, "ASK the color").await;
        let asked = t.request(&chat, 1).await;
        let answer = json!({"chat": chat, "request_id": asked.request_id, "choice": "blue"});
        // The owner changes the level: he holds its lock.
        let changing = t.engine().inner.chief.act.level_line().await;
        let owner = async move {
            tokio::time::sleep(Duration::from_millis(300)).await;
            assert!(t.c.answers().is_empty(), "no answer while the level changes: {:?}", t.c.answers());
            t.level(t.id(), YouSteer, &t.thread.chat_id);
            drop(changing);
        };
        let (refused, ()) = tokio::join!(t.refusal("answer_question", answer.clone()), owner);
        assert_eq!(refused, OWNER_ANSWERS);
        assert!(t.c.answers().is_empty(), "{:?}", t.c.answers());
        assert!(t.decisions(t.id()).is_empty());
        // The owner gives it back: the question is Chief's to answer.
        t.steer();
        t.done("answer_question", answer).await;
        assert_eq!(t.answers(1).await.len(), 1);
        t.turns(&chat, 1).await;
    }

    /// What `read_chat` prints for a question that waits is read from its
    /// `approval_requested` event: the labels of the options of the
    /// question, and for the end of a plan mode the words of `options`.
    /// `answer_question` takes each of them, as it is there.
    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_answer_question_takes_the_labels_that_the_events_of_the_engine_give() {
        let t = T::new().await;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        // A question with choices: each label of its event answers it.
        let mut labels: Vec<String> = Vec::new();
        for turn in 1..=2 {
            t.chief_says(&chat, "ASK the color").await;
            let asked = t.request(&chat, turn).await;
            let input: Value = serde_json::from_str(&asked.input_json).expect("the input of the question");
            let options = input["questions"][0]["options"].as_array().expect("its options");
            let label_of = |option: &Value| option["label"].as_str().expect("a label").to_string();
            labels = options.iter().map(label_of).collect();
            assert_eq!(labels, ["Blue", "Red"]);
            let label = &labels[turn - 1];
            // One that is not there is refused with those that are.
            let wrong = answer_to(&chat, &asked.request_id, json!({"choice": format!("{label}ish")}));
            assert_eq!(
                t.refusal("answer_question", wrong).await,
                format!("\"{label}ish\" is not a choice of this question. Its choices: \"Blue\", \"Red\".")
            );
            // The first as it is, the second with spaces and another case.
            let given = match turn {
                1 => label.clone(),
                _ => format!("  {} \n", label.to_uppercase()),
            };
            let right = answer_to(&chat, &asked.request_id, json!({"choice": given}));
            t.done("answer_question", right).await;
            let told = format!("{FROM_CHIEF}\n\nThe answer to your question: {label}");
            let got = t.answers(turn).await;
            assert_eq!(got[turn - 1]["response"]["message"].as_str(), Some(told.as_str()));
            t.turns(&chat, turn).await;
        }
        let question = "Which color for the button?".to_string();
        assert_eq!(
            t.decisions(t.id()),
            [(question.clone(), labels[0].clone()), (question, labels[1].clone())],
            "the decision: the question in one line, and the label"
        );

        // The end of a plan mode: the options of its event, in the words
        // that `read_chat` prints for them (`choice "allow once"`).
        let words = |asked: &pb::ApprovalRequested| -> Vec<&str> {
            let printed = asked.options().map(|option| match option {
                pb::ApprovalOption::AllowOnce => "allow once",
                pb::ApprovalOption::Deny => "deny",
                other => panic!("Claude offers no {other:?} for a plan"),
            });
            printed.collect()
        };
        t.chief_says(&chat, "PLAN").await;
        let asked = t.request(&chat, 3).await;
        assert_eq!(words(&asked), ["allow once", "deny"]);
        let deny = json!({"choice": words(&asked)[1], "text": "Keep the old color."});
        t.done("answer_question", answer_to(&chat, &asked.request_id, deny)).await;
        assert_eq!(
            t.answers(3).await[2]["response"],
            json!({"behavior": "deny", "message": format!("{FROM_CHIEF}\n\nKeep planning. Keep the old color.")})
        );
        t.turns(&chat, 3).await;
        t.chief_says(&chat, "PLAN").await;
        let asked = t.request(&chat, 4).await;
        let allow = json!({"choice": words(&asked)[0]});
        t.done("answer_question", answer_to(&chat, &asked.request_id, allow)).await;
        assert_eq!(t.answers(4).await[3]["response"]["behavior"].as_str(), Some("allow"));
        t.turns(&chat, 4).await;
        let decided = t.decisions(t.id());
        assert_eq!(
            (decided[2].1.as_str(), decided[3].1.as_str()),
            ("deny. Keep the old color.", "allow once"),
            "the label, and the text that was given with it"
        );
        // The lines of the wake of the thread held the same labels.
        let lines = t.waiting(&t.thread.chat_id);
        let colors = "Choices: \"Blue\" (As the logo), \"Red\" (As the alerts).";
        assert!(lines[0].contains(colors), "{}", lines[0]);
        let plan = lines.iter().find(|line| line.contains("asks to leave its plan mode"));
        let plan = plan.expect("the line of the plan");
        assert!(
            plan.contains("Choices: \"allow once\" (it goes on with its plan), \"deny\" ("),
            "{plan}"
        );
    }

    /// The arguments of `answer_question` for one request, with more.
    fn answer_to(chat: &str, request_id: &str, more: Value) -> Value {
        let mut answer = json!({"chat": chat, "request_id": request_id});
        for (name, value) in more.as_object().expect("an object") {
            answer[name] = value.clone();
        }
        answer
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_chief_answers_the_end_of_a_plan_mode() {
        let t = T::new().await;
        t.steer();
        let chat = t.c.claude_chat().await.chat_id;
        t.chief_says(&chat, "PLAN").await;
        let asked = t.request(&chat, 1).await;
        assert_eq!(asked.tool_name, "ExitPlanMode");
        let answer = |more: Value| answer_to(&chat, &asked.request_id, more);
        assert_eq!(
            t.refusal("answer_question", answer(json!({"text": "Looks fine."}))).await,
            "Answer the end of a plan mode with one of its choices: \"allow once\", \"deny\"."
        );
        assert_eq!(
            t.refusal("answer_question", answer(json!({"choice": "yes"}))).await,
            "\"yes\" is not a choice of this question. Its choices: \"allow once\", \"deny\"."
        );
        assert_eq!(
            t.refusal("answer_question", answer(json!({"choice": "deny"}))).await,
            "With \"deny\", say in text what to change."
        );
        assert!(t.decisions(t.id()).is_empty(), "a refusal answers nothing");
        assert_eq!(t.c.c.listed(&chat).pending_approvals, 1);

        // "deny": the agent keeps planning, with Chief's words.
        let place = where_line("demo", &t.workspace().name, "PLAN");
        let deny = answer(json!({"choice": "Deny", "text": "Keep the old color."}));
        assert_eq!(
            t.done("answer_question", deny).await,
            format!("Answered {place}: deny. Keep the old color. The owner reads it in the result of the workspace.")
        );
        assert_eq!(
            t.answers(1).await[0]["response"],
            json!({"behavior": "deny", "message": format!("{FROM_CHIEF}\n\nKeep planning. Keep the old color.")})
        );
        t.turns(&chat, 1).await;

        // "allow once": the agent goes on with its plan.
        t.chief_says(&chat, "PLAN").await;
        let again = t.request(&chat, 2).await;
        let allow = json!({"chat": chat, "request_id": again.request_id, "choice": "allow once", "text": "Go."});
        assert_eq!(
            t.done("answer_question", allow).await,
            format!(
                "Answered {place}: allow once. Go. The owner reads it in the result of the workspace. Your text was not given to \
                 the agent: a plan that goes on takes none. Use send for it."
            )
        );
        assert_eq!(
            t.answers(2).await[1]["response"],
            json!({"behavior": "allow", "updatedInput": {"plan": "1. Make the button blue.\n2. Add a test."}})
        );
        t.turns(&chat, 2).await;
        let question = "May it leave its plan mode with this plan? 1. Make the button blue. 2. Add a test.".to_string();
        assert_eq!(
            t.decisions(t.id()),
            [
                (question.clone(), "deny. Keep the old color.".to_string()),
                (question, "allow once. Go.".to_string())
            ]
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_answer_question_refuses_each_with_its_sentence() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let chat = t.c.claude_chat().await.chat_id;
        t.c.c.send(&chat, "ASK the color").await;
        let asked = t.request(&chat, 1).await;
        let answer = |more: Value| answer_to(&chat, &asked.request_id, more);
        // The arguments.
        assert_eq!(t.refusal("answer_question", json!({})).await, "chat is needed: a text.");
        assert_eq!(
            t.refusal("answer_question", json!({"chat": chat})).await,
            "request_id is needed: a text."
        );
        assert_eq!(
            t.refusal("answer_question", answer(json!({"choice": 3}))).await,
            "choice must be a text."
        );
        let long = "x".repeat(CHIEF_TEXT_MAX_BYTES + 1);
        assert_eq!(
            t.refusal("answer_question", answer(json!({"text": long}))).await,
            format!("text is at most {CHIEF_TEXT_MAX_BYTES} bytes.")
        );
        let unknown = json!({"chat": "c9", "request_id": "r", "choice": "Blue"});
        assert_eq!(
            t.refusal("answer_question", unknown).await,
            "No chat c9. Call overview for the IDs."
        );

        // A workspace that is not at "Chief steers".
        let owners = "The owner steers this workspace: the questions of its agents are his to answer.";
        assert_eq!(t.refusal("answer_question", answer(json!({"choice": "Blue"}))).await, owners);
        t.level(t.id(), ChiefDrafts, thread);
        assert_eq!(t.refusal("answer_question", answer(json!({"choice": "Blue"}))).await, owners);
        t.steer();

        // A request that is gone: here, one that never was.
        let gone = "This question is gone: it has its answer, or its turn ended.";
        let never = json!({"chat": chat, "request_id": "none", "choice": "Blue"});
        assert_eq!(t.refusal("answer_question", never).await, gone);
        // A choice that the question does not have, and no answer at all.
        assert_eq!(
            t.refusal("answer_question", answer(json!({"choice": "Green"}))).await,
            "\"Green\" is not a choice of this question. Its choices: \"Blue\", \"Red\"."
        );
        assert_eq!(t.refusal("answer_question", answer(json!({}))).await, "Give a choice or a text.");
        assert_eq!(
            t.refusal("answer_question", answer(json!({"choice": " ", "text": "\n"}))).await,
            "Give a choice or a text."
        );
        // No refusal answered anything: the question waits, nothing is kept.
        assert_eq!(t.c.c.listed(&chat).pending_approvals, 1);
        assert!(t.decisions(t.id()).is_empty());
        assert!(!t.c.c.bin.join("answers.jsonl").exists());

        // An answer in Chief's own words, with no choice.
        let own = answer(json!({"text": "Green, as the brand book says."}));
        t.done("answer_question", own).await;
        let told = format!("{FROM_CHIEF}\n\nThe answer to your question: Green, as the brand book says.");
        assert_eq!(t.answers(1).await[0]["response"]["message"].as_str(), Some(told.as_str()));
        t.turns(&chat, 1).await;
        assert_eq!(
            t.decisions(t.id()),
            [(
                "Which color for the button?".to_string(),
                "Green, as the brand book says.".to_string()
            )]
        );
        // Its turn ended: gone.
        assert_eq!(t.refusal("answer_question", answer(json!({"choice": "Blue"}))).await, gone);

        // A permission is the owner's, whatever Chief answers.
        t.chief_says(&chat, "PERMISSION").await;
        let permission = t.request(&chat, 2).await;
        let allow = json!({"chat": chat, "request_id": permission.request_id, "choice": "allow once"});
        assert_eq!(
            t.refusal("answer_question", allow).await,
            "This is a permission to use Bash, not a question: only the owner gives it."
        );
        assert_eq!(t.c.c.listed(&chat).pending_approvals, 1);
        assert_eq!(t.decisions(t.id()).len(), 1);
        t.c.c.answer(&chat, &permission.request_id, pb::ApprovalOption::AllowOnce).await;
        t.turns(&chat, 2).await;
    }

    // ------------------------------------------------ items (section 7)

    fn choice(choice_id: &str, label: &str) -> pb::ChiefChoice {
        pb::ChiefChoice {
            choice_id: choice_id.into(),
            label: label.into(),
        }
    }

    /// The items that the `host` stream published since the last call.
    fn published(host: &mut tokio::sync::broadcast::Receiver<(u64, Event)>) -> Vec<pb::ChiefItem> {
        let mut items = Vec::new();
        while let Ok((_, event)) = host.try_recv() {
            if let Event::ChiefItemUpserted(item) = event {
                items.push(item);
            }
        }
        items
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_ask_owner_puts_a_question_on_needs_you_and_its_answer_wakes_the_thread() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let mut host = t.c.c.w.registry.subscribe_host().events;
        let asked = json!({
            "title": "Which color\nfor the button?",
            "body": "The designer left no word.\nBlue is the logo.",
            "choices": ["Blue", " Red "],
            "workspace": t.id(),
        });
        assert_eq!(
            t.done("ask_owner", asked).await,
            "Asked the owner: \"Which color for the button?\". It waits on \"Needs you\". Go on: his answer comes as a message \
             from Bastion."
        );
        let item = t.open_items().remove(0);
        let expected = pb::ChiefItem {
            item_id: item.item_id.clone(),
            thread_id: thread.clone(),
            kind: pb::ChiefItemKind::Question as i32,
            workspace_id: t.id().to_string(),
            title: "Which color for the button?".into(),
            body: "The designer left no word.\nBlue is the logo.".into(),
            choices: vec![choice("1", "Blue"), choice("2", "Red")],
            created_ms: item.created_ms,
            ..Default::default()
        };
        assert_eq!(item, expected);
        assert!(item.created_ms > 0 && bastion_protocol::ids::is_valid_id(&item.item_id));
        assert_eq!(published(&mut host), std::slice::from_ref(&item));
        assert!(t.waiting(thread).is_empty(), "Chief goes on: nothing wakes it yet");

        // Rule 1: the answer is stored, the item is published as answered,
        // the event goes out, and the thread is woken.
        let mut events = t.engine().chief_events();
        let answered = t.answer(&item.item_id, "2", " As the alerts. ").await.expect("answered");
        assert!(answered.answered_ms > 0);
        let expected = pb::ChiefItem {
            choice_id: "2".into(),
            note: "As the alerts.".into(),
            answered_ms: answered.answered_ms,
            ..item.clone()
        };
        assert_eq!(answered, expected);
        assert!(t.open_items().is_empty(), "it left the open ones");
        assert_eq!(
            published(&mut host),
            std::slice::from_ref(&answered),
            "published once more, with its answer"
        );
        let stored = |t: &T| t.c.c.w.store.lock().expect("lock").chief_item(&item.item_id).expect("read");
        assert_eq!(stored(&t), Some(answered.clone()));
        let mut seen = Vec::new();
        while let Ok(event) = events.try_recv() {
            seen.push(event);
        }
        let told = ChiefEvent::ItemAnswered {
            item_id: item.item_id.clone(),
        };
        assert!(seen.contains(&told), "{seen:?}");
        let line = format!(
            "The owner answered your question \"Which color for the button?\" (workspace {}): Red. His note: As the alerts.",
            t.id()
        );
        assert_eq!(t.lines(thread, 1).await, std::slice::from_ref(&line));
        // An item that has its answer cannot be answered again.
        assert_eq!(
            t.refused_answer(&item.item_id, "1", "").await,
            (
                ErrorCode::FailedPrecondition as i32,
                "This item has its answer already.".to_string()
            )
        );
        assert_eq!(stored(&t), Some(answered));
        t.settled().await;
        assert_eq!(t.waiting(thread).len(), 1, "one line for one answer");
        t.advance(CHIEF_WAKE_QUIET);
        assert_eq!(t.wakes(thread, 1).await, [format!("{FROM_BASTION}\n\n{line}")]);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_an_item_takes_the_answer_that_its_kind_asks_for() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let invalid = |words: &str| (ErrorCode::InvalidArgument as i32, words.to_string());
        // Rule 3: a question with no choice needs a note.
        t.done("ask_owner", json!({"title": "What name?", "body": "For the app."})).await;
        let open = t.open_items().remove(0);
        assert!(open.choices.is_empty() && open.workspace_id.is_empty());
        let note = invalid("Write your answer in a note.");
        assert_eq!(t.refused_answer(&open.item_id, "", "").await, note);
        assert_eq!(t.refused_answer(&open.item_id, "", " \n").await, note);
        assert_eq!(
            t.refused_answer(&open.item_id, "1", "Bastion").await,
            invalid("This item has no such choice.")
        );
        let long = "x".repeat(CHIEF_TEXT_MAX_BYTES + 1);
        assert_eq!(
            t.refused_answer(&open.item_id, "", &long).await,
            invalid(&format!("A note has at most {CHIEF_TEXT_MAX_BYTES} bytes."))
        );
        assert_eq!(t.open_items().len(), 1, "a refusal answers nothing");
        t.answer(&open.item_id, "", "Bastion").await.expect("answered");
        assert_eq!(
            t.lines(thread, 1).await,
            ["The owner answered your question \"What name?\": Bastion"]
        );

        // A question with choices: a choice, a note, or both.
        let colors = json!({"title": "Which color?", "body": "For the button.", "choices": ["Blue", "Red"]});
        t.done("ask_owner", colors).await;
        let picked = t.open_items().remove(0);
        assert_eq!(
            t.refused_answer(&picked.item_id, "", "").await,
            invalid("Pick a choice, or write your answer in a note.")
        );
        assert_eq!(
            t.refused_answer(&picked.item_id, "3", "").await,
            invalid("This item has no such choice.")
        );
        t.answer(&picked.item_id, "", "Neither: green.").await.expect("answered");
        assert_eq!(
            t.lines(thread, 2).await[1],
            "The owner answered your question \"Which color?\": Neither: green."
        );
        // An item that is not there.
        let none = t.answer(&new_id(), "1", "").await.expect_err("no item");
        assert_eq!(none.code, ErrorCode::NotFound as i32);

        // What `ask_owner` refuses, each with its sentence.
        let body = json!("For the button.");
        let long = "x".repeat(CHIEF_TEXT_MAX_BYTES + 1);
        let seven = json!(["1", "2", "3", "4", "5", "6", "7"]);
        for (arguments, sentence) in [
            (json!({"body": body}), "title is needed: a text.".to_string()),
            (json!({"title": " \n ", "body": body}), "title is needed: a text.".to_string()),
            (json!({"title": "Which?"}), "body is needed: a text.".to_string()),
            (
                json!({"title": "Which?", "body": long}),
                format!("body is at most {CHIEF_TEXT_MAX_BYTES} bytes."),
            ),
            (
                json!({"title": "Which?", "body": body, "choices": "Blue"}),
                "choices must be a list of texts.".to_string(),
            ),
            (
                json!({"title": "Which?", "body": body, "choices": seven}),
                "At most 6 choices.".to_string(),
            ),
            (
                json!({"title": "Which?", "body": body, "choices": ["Blue", " "]}),
                "A choice is a text that is not empty.".to_string(),
            ),
            (
                json!({"title": "Which?", "body": body, "choices": ["Blue", "Red", "Blue "]}),
                "Two choices are the same: \"Blue\".".to_string(),
            ),
            (
                json!({"title": "Which?", "body": body, "workspace": "w9"}),
                "No workspace w9. Call overview for the IDs.".to_string(),
            ),
        ] {
            assert_eq!(t.refusal("ask_owner", arguments.clone()).await, sentence, "{arguments}");
        }
        assert!(t.open_items().is_empty(), "a refusal makes no item");
        // Six choices are the most.
        let six = json!({"title": "Which?", "body": body, "choices": ["1", "2", "3", "4", "5", "6"]});
        t.done("ask_owner", six).await;
        assert_eq!(t.open_items()[0].choices.len(), CHIEF_CHOICES_MAX);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_report_result_brings_one_result_of_a_workspace() {
        let t = T::new().await;
        let thread = &t.thread.chat_id;
        let invalid = |words: &str| (ErrorCode::InvalidArgument as i32, words.to_string());
        let report = |summary: &str| json!({"workspace": t.id(), "summary": summary});
        // Only for a workspace at "Chief steers".
        assert_eq!(
            t.refusal("report_result", report("Done.")).await,
            "The owner steers this workspace: a result is for a workspace that you steer."
        );
        for (arguments, sentence) in [
            (json!({"summary": "Done."}), "workspace is needed: a text."),
            (json!({"workspace": t.id()}), "summary is needed: a text."),
            (
                json!({"workspace": "w9", "summary": "Done."}),
                "No workspace w9. Call overview for the IDs.",
            ),
        ] {
            assert_eq!(t.refusal("report_result", arguments).await, sentence);
        }
        t.steer();

        // Two turns there, and the first action of Chief 72 minutes ago.
        let chat = t.c.claude_chat().await.chat_id;
        t.chief_says(&chat, "One.").await;
        t.turns(&chat, 1).await;
        t.chief_says(&chat, "Two.").await;
        t.turns(&chat, 2).await;
        let action = |minutes_ago: u64| pb::ChiefAction {
            action_id: new_id(),
            thread_id: thread.clone(),
            kind: pb::ChiefActionKind::Send as i32,
            state: pb::ChiefActionState::Done as i32,
            workspace_id: t.id().to_string(),
            created_ms: now_ms() - minutes_ago * 60_000 - 5_000,
            ..Default::default()
        };
        {
            let store = t.c.c.w.store.lock().expect("lock");
            store.put_chief_action(&action(10)).expect("an action");
            store.put_chief_action(&action(72)).expect("the first action");
        }
        assert_eq!(
            t.done("report_result", report("The login is fixed.\nTwo tests added.")).await,
            format!(
                "The result of {} waits for the owner on \"Needs you\" (2 turns in 1 h 12 min). His answer comes as a message \
                 from Bastion.",
                t.place()
            )
        );
        let item = t.open_items().remove(0);
        let expected = pb::ChiefItem {
            item_id: item.item_id.clone(),
            thread_id: thread.clone(),
            kind: pb::ChiefItemKind::Result as i32,
            workspace_id: t.id().to_string(),
            title: t.workspace().name.clone(),
            body: "The login is fixed.\nTwo tests added.".into(),
            // Rule 2.
            choices: vec![choice("right", "Looks right"), choice("wrong", "Something is wrong")],
            cost: "2 turns in 1 h 12 min".into(),
            created_ms: item.created_ms,
            ..Default::default()
        };
        assert_eq!(item, expected);

        // Rule 5: a second report replaces the body of the first.
        assert_eq!(
            t.done("report_result", report("The login is fixed. Three tests.")).await,
            format!(
                "Replaced the summary of the result of {} that waits for the owner (2 turns in 1 h 12 min).",
                t.place()
            )
        );
        let replaced = pb::ChiefItem {
            body: "The login is fixed. Three tests.".into(),
            ..item.clone()
        };
        assert_eq!(t.open_items(), std::slice::from_ref(&replaced), "one open result for a workspace");

        // Rule 2: "wrong" needs a note, and a result needs one of the two.
        assert_eq!(
            t.refused_answer(&item.item_id, "", "Fine.").await,
            invalid("Say whether it looks right or something is wrong.")
        );
        assert_eq!(
            t.refused_answer(&item.item_id, "wrong", "").await,
            invalid("Say in a note what is wrong.")
        );
        assert_eq!(
            t.refused_answer(&item.item_id, "maybe", "x").await,
            invalid("This item has no such choice.")
        );
        assert_eq!(t.open_items(), [replaced]);
        t.answer(&item.item_id, "wrong", "The logout is broken.").await.expect("answered");
        assert_eq!(
            t.lines(thread, 3).await[2],
            format!(
                "The owner answered the result of \"{}\" (workspace {}): Something is wrong. His note: The logout is broken.",
                t.workspace().name,
                t.id()
            )
        );
        // After its answer the next report is a new item; "right" needs no note.
        t.done("report_result", report("The logout is fixed too.")).await;
        let next = t.open_items().remove(0);
        assert_ne!(next.item_id, item.item_id);
        let right = t.answer(&next.item_id, "right", "").await.expect("answered");
        assert_eq!((right.choice_id.as_str(), right.note.as_str()), ("right", ""));
        assert!(t.lines(thread, 4).await[3].ends_with(": Looks right."));

        // The PR of the workspace, from its row of "left before merge"; and
        // a workspace where Chief did nothing yet has no time to count.
        let other = t.store_only_workspace("oslo");
        t.progress(pb::WorkspaceProgress {
            workspace_id: other.workspace_id.clone(),
            stage: pb::WorkspaceStage::InReview as i32,
            left: vec![
                pb::LeftRow {
                    id: crate::progress::COMMITTED.into(),
                    url: "https://example.com/not-the-pr".into(),
                    ..Default::default()
                },
                pb::LeftRow {
                    id: crate::progress::PR_OPEN.into(),
                    url: "https://github.com/acme/demo/pull/42".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        });
        assert_eq!(
            t.done("report_result", json!({"workspace": other.workspace_id, "summary": "Done."}))
                .await,
            format!(
                "The result of {} waits for the owner on \"Needs you\" (0 turns). His answer comes as a message from Bastion.",
                workspace_place("demo", &other)
            )
        );
        let with_pr = t.open_items().remove(0);
        assert_eq!(
            (with_pr.pull_request_url.as_str(), with_pr.cost.as_str(), with_pr.title.as_str()),
            ("https://github.com/acme/demo/pull/42", "0 turns", "oslo")
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3004_at_most_100_items_are_open() {
        let t = T::new().await;
        t.steer();
        assert_eq!(CHIEF_ITEMS_OPEN_MAX, 100);
        let mut first = String::new();
        for n in 0..CHIEF_ITEMS_OPEN_MAX - 1 {
            let item = pb::ChiefItem {
                item_id: new_id(),
                thread_id: t.thread.chat_id.clone(),
                kind: pb::ChiefItemKind::Question as i32,
                title: format!("question {n}"),
                created_ms: 1 + n as u64,
                ..Default::default()
            };
            t.engine().publish_chief_item(&item).expect("published");
            if n == 0 {
                first = item.item_id;
            }
        }
        // The hundredth fits; one more is refused, a question or a result.
        t.done("report_result", json!({"workspace": t.id(), "summary": "Done."})).await;
        assert_eq!(t.open_items().len(), CHIEF_ITEMS_OPEN_MAX);
        let full = "Too many items wait for the owner: at most 100. Wait for his answers.";
        let question = json!({"title": "Which?", "body": "For the button."});
        assert_eq!(t.refusal("ask_owner", question.clone()).await, full);
        let other = t.store_only_workspace("oslo");
        let result = json!({"workspace": other.workspace_id, "summary": "Done."});
        assert_eq!(t.refusal("report_result", result).await, full);
        // The result that waits is replaced all the same: it is no new item.
        let again = json!({"workspace": t.id(), "summary": "Done, and tested."});
        let replaced = t.done("report_result", again).await;
        assert!(replaced.starts_with("Replaced the summary of the result of "), "{replaced}");
        assert_eq!(t.open_items().len(), CHIEF_ITEMS_OPEN_MAX);
        // An answer makes room.
        t.answer(&first, "", "Blue.").await.expect("answered");
        t.done("ask_owner", question).await;
        assert_eq!(t.open_items().len(), CHIEF_ITEMS_OPEN_MAX);
    }
}
