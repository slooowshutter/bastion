//! Card E3003. Chief's tools that act, the level of a workspace and the
//! owner's decision on an action (CONTRACTS-30.md section 3 and 5.2).
//!
//! The lead wrote the signatures and the calls (card S3001):
//! `Engine::chief_tools` offers `tools()` to a thread, `Engine::chief_tool`
//! hands the nine tools to `call`, `Engine::run` calls `set_workspace_level`
//! and `decide_chief_action`, and `chief::start` calls `start`.
//!
//! **One action changes once.** An action leaves `HELD` or `DRAFT` by the
//! task of its hold, by a decision of the owner, or by the engine that drops
//! a draft. Each of them takes the action first (`State::taken`), reads it
//! again from the store, and changes it only when it still is what it
//! expects. So a hold and an undo of one moment never both win.
//!
//! **What ran is not run twice.** The prompt of an action has the ID of the
//! action as its prompt ID, so a second `send_prompt_as` of it is the repeat
//! that changes nothing. A start saves its workspace and its chat on the
//! action as soon as they exist. An engine that stopped in the middle goes
//! on from there at its next start (step 7).
//!
//! **The level is read again when a hold ends.** The owner may take a
//! workspace back while a message is held: it then fails with "The owner
//! steers this workspace." and is not sent. The read and the act are one
//! step against `set_workspace_level` (`State::making`). A draft that the
//! owner sends needs no level: his Send is the yes.
//!
//! **The four tools that cannot be undone** never look at the level, at the
//! approval mode or at a tool state. Each call reads what it is about to do,
//! says it whole in the question (`hub_approval::ask_once`), and runs only
//! after an Allow once of an app. A merge is of the commit that the question
//! was about (`--match-head-commit`), and an archive keeps every file that
//! its preview named.
//!
//! **The yes is for what the question named** (card E3010): the commit of
//! the branch with its subject, the open pull request with its title, base
//! and head, the files of the archive. After the yes each is read again, and
//! anything that moved means nothing is done and Chief is told what. A push
//! sends that commit (`<sha>:refs/heads/<branch>`), never the branch as it
//! is then. A title or a body is quoted, never part of the sentence.
//!
//! **A held stop runs once.** It is stored as started (`DONE`) before it
//! interrupts, so an engine killed after the interrupt does not stop a
//! second turn at its next start.
//!
//! **Rule 7 of section 3 is counted from what is stored.** The messages of
//! Chief are its actions of the store; when their prompts were accepted is in
//! the rows of the prompts. The store has no list of the prompts of a
//! workspace by author, so the owner's last word is read from the stored
//! events of its chats (`read_events`), newest first and only as far back as
//! the oldest message that still counts. What was read is kept in memory, so
//! a later call reads the new events only; after a restart it is read again.

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, Weak};
use std::time::Duration;

use bastion_agent::hub::CallOutcome;
use bastion_agent::tools::{ChiefTool, HubTool};
use bastion_core::EngineError;
use bastion_core::limits::{
    BUILD_READY_WAIT, CHIEF_DRAFTS_MAX, CHIEF_STEER_SENDS_MAX, CHIEF_TEXT_MAX_BYTES, CHIEF_UNDO_WAIT, EVENT_NAME_MAX_BYTES,
    EVENT_TEXT_MAX_BYTES, IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES, PR_BODY_MAX_BYTES, PR_TITLE_MAX, TOOL_TIMEOUT,
};
use bastion_core::text;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ChiefActionKind as Kind;
use bastion_protocol::pb::ChiefActionState as ActionState;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::{ChatRow, ProjectRow};
use serde_json::{Value, json};
use tokio::sync::broadcast::error::RecvError;
use tokio::sync::{broadcast, watch};

use super::{AUTHOR_CHIEF, ChiefEvent, answered, argument, hub_tool, level_of, optional_argument, refused, unknown_id, where_line};
use crate::chats::hub_approval::{self, Asked};
use crate::chats::hub_calls::CallGuard;
use crate::chats::{check_argument, check_model, title_line};
use crate::engine::{Engine, Inner, failed, now_ms, workspace_env, workspace_folder};
use crate::git;
use crate::helpers::lock;
use crate::logs::redact::hide;
use crate::pulls;
use crate::talk_todo_pr::fenced;
use crate::tools::{ToolRun, run};

/// Step 2 of 5.2, and the problem of a held action whose workspace the
/// owner took back.
const OWNER_STEERS: &str = "The owner steers this workspace.";

/// Step 3 of 5.2: the answer of a tool whose action became a draft.
const DRAFTED: &str = "Drafted for the owner: he steers this workspace. Tell him the draft waits.";

/// Step 8 of 5.2.
const TOO_MANY_DRAFTS: &str = "Too many drafts wait for the owner.";

/// Section 3 rule 8, for Chief's own workspace.
const OWN_WORKSPACE: &str = "This is your own workspace: it takes no action.";

/// Section 3 rule 4, as 4.2 words it.
const OWN_PROJECT: &str = "This is Chief's own project.";

/// 5.2 step 5: a pair of a state and a decision that is not one of the three.
const WRONG_PAIR: &str = "Only a held action is undone, and only a draft is sent or dropped.";

/// A decision on an action that its hold or another decision changes now.
const TAKEN: &str = "This action changes right now.";

/// What this card keeps in memory (`Inner::chief`). Card E3003 adds its
/// private fields: what makes one action run once, and its clock.
pub(crate) struct State {
    /// The actions that leave `HELD` or `DRAFT` now. Who puts an ID in
    /// first changes that action; the others leave it as it is.
    taken: Mutex<HashSet<String>>,
    /// The clock of the hold. `None`: the clock of the host. A test holds
    /// it at a time and moves it (`Engine::set_chief_clock`).
    clock: watch::Sender<Option<u64>>,
    /// One tool makes an action at a time, one level changes at a time, and
    /// one action reads the level and acts at a time: rule 7 of section 3
    /// and the limit of the drafts count what the call before stored, and a
    /// change of level is never between the read of a held action and its
    /// act.
    making: Arc<tokio::sync::Mutex<()>>,
    /// Rule 7 of section 3, by workspace: what the events of its chats said
    /// of the owner so far. Made again from the journals after a restart.
    owners: Mutex<HashMap<String, OwnerWords>>,
    /// The line of the publishes of a workspace (`Engine::publish_workspace`).
    publishing: Mutex<()>,
}

impl Default for State {
    fn default() -> State {
        State {
            taken: Mutex::new(HashSet::new()),
            clock: watch::channel(None).0,
            making: Arc::default(),
            owners: Mutex::new(HashMap::new()),
            publishing: Mutex::new(()),
        }
    }
}

impl State {
    /// The time of the clock of the hold, in milliseconds.
    fn now(&self) -> u64 {
        (*self.clock.borrow()).unwrap_or_else(now_ms)
    }

    /// The line of the publishes of a workspace: who holds it reads the
    /// level of the store and publishes, as one step. Never held across an
    /// await, and never taken with the store or the registry held.
    pub(crate) fn publish_line(&self) -> MutexGuard<'_, ()> {
        lock(&self.publishing)
    }

    /// The lock under which the level of a workspace changes (`making`):
    /// `answer_question` reads the level and answers under it, as a held
    /// action reads it and acts (section 3), so a change of level comes
    /// before the read or after the answer, never between.
    pub(crate) async fn level_line(&self) -> tokio::sync::MutexGuard<'_, ()> {
        self.making.lock().await
    }
}

/// What the events of the chats of one workspace said of the owner.
#[derive(Default)]
struct OwnerWords {
    /// When the newest prompt of the owner that was found was accepted. 0: none.
    wrote_ms: u64,
    /// By chat: the number of its newest event that was read.
    read: HashMap<String, u64>,
}

/// An action that one task changes now (`State::taken`). Dropping it gives
/// the action back, unless what it did could not be stored.
struct Taken {
    engine: Engine,
    action_id: String,
    kept: bool,
}

impl Taken {
    /// The action ran and its end could not be stored: nobody takes it
    /// again in this run of the engine. The next start runs it again, and
    /// what was done is not done twice.
    fn keep(mut self) {
        self.kept = true;
    }
}

impl Drop for Taken {
    fn drop(&mut self) {
        if !self.kept {
            lock(&self.engine.inner.chief.act.taken).remove(&self.action_id);
        }
    }
}

/// A workspace that a tool names, with its project.
struct Place {
    project: ProjectRow,
    workspace: pb::Workspace,
}

impl Place {
    /// "→ project / workspace".
    fn line(&self) -> String {
        where_line(&self.project.name, &self.workspace.name, "")
    }
}

/// The agent, the model and the effort of a start (as `CreateChat`).
struct Start {
    agent: String,
    model: String,
    effort: String,
}

/// The open pull request of the branch of a workspace, as GitHub says now.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Pull {
    number: u32,
    title: String,
    /// The branch that it merges into.
    base: String,
    /// The commit of its head.
    head: String,
}

/// A commit that the words of a question name (5.2, "What the yes is
/// for").
#[derive(Debug, Clone, PartialEq, Eq)]
struct Commit {
    /// The whole SHA.
    sha: String,
    /// The SHA as git abbreviates it; the whole SHA when the git of the
    /// workspace does not have the commit.
    short: String,
    /// Its subject. `None`: the git of the workspace does not have it.
    subject: Option<String>,
}

/// Where `gh` runs for a workspace.
struct Github {
    /// `<owner>/<name>`.
    repo: String,
    env: Vec<(String, String)>,
    folder: PathBuf,
}

/// What a tool that asks does after the owner's yes, with what its
/// question named: each is read again before the deed.
enum Deed {
    Push {
        github: Github,
        commit: Commit,
        pull: Option<Pull>,
    },
    Open {
        github: Github,
        commit: Commit,
        pull: Option<Pull>,
        title: String,
        body: String,
    },
    Merge {
        github: Github,
        pull: Pull,
        method: &'static str,
    },
    Archive {
        lost: Vec<pb::LostFile>,
        choices: Vec<pb::ArchiveChoice>,
    },
}

/// The question of a tool that asks: its title, the whole of what will
/// happen, and what to do after the yes.
struct Plan {
    place: Place,
    title: &'static str,
    words: String,
    deed: Deed,
}

/// The nine tools of 5.2, in its order, each made with `chief::hub_tool`
/// and no read-only hint: `send` (`chat`, `text`), `start_workspace`
/// (`project`, `prompt`, and `agent`, `model`, `effort`, optional),
/// `start_chat` (`workspace`, `prompt`, `agent`, `model`, `effort`),
/// `stop_chat` (`chat`), `open_pull_request` (`workspace`, `title`,
/// `body`), `push_branch` (`workspace`), `merge_pull_request`
/// (`workspace`), `archive_workspace` (`workspace`), `save_idea` (`text`).
pub(crate) fn tools() -> Vec<HubTool> {
    const CHAT: (&str, &str) = ("chat", "The ID of the chat, as overview prints it.");
    const WORKSPACE: (&str, &str) = ("workspace", "The ID of the workspace, as overview prints it.");
    const PROMPT: (&str, &str) = ("prompt", "The first prompt: what to do, and what done looks like.");
    const START: [(&str, &str); 3] = [
        ("agent", "The ID of an agent. Left out: claude."),
        ("model", "A model of that agent. Left out: its default."),
        ("effort", "An effort of that agent. Left out: its default."),
    ];
    let asks = "The owner is asked first, every time, and it runs only after his yes.";
    let hold = CHIEF_UNDO_WAIT.as_secs();
    let tool =
        |tool: ChiefTool, description: &str, required: &[(&str, &str)], optional: &[(&str, &str)]| {
            let mut properties: serde_json::Map<String, Value> = required
                .iter()
                .chain(optional)
                .map(|(name, says)| (name.to_string(), json!({ "type": "string", "description": says })))
                .collect();
            if matches!(tool, ChiefTool::Send | ChiefTool::StartChat | ChiefTool::StartWorkspace) {
                let field = if matches!(tool, ChiefTool::Send) { "text" } else { "prompt" };
                let plain = properties.remove(field).unwrap_or_default();
                properties.insert(field.into(), json!({
                "description": "Use a string for a message or an object with a brief to require a worker report.",
                "anyOf": [plain, {
                    "type": "object", "additionalProperties": false, "required": ["brief"],
                    "properties": {
                        "brief": {"type":"string", "minLength":1, "description":"The assignment and how to check it."},
                        "requests": {
                            "type":"array", "description":"Link each outcome to exact delivered prompt IDs in this Chief conversation.",
                            "items": {
                                "type":"object", "additionalProperties":false, "required":["title","prompts"],
                                "properties": {
                                    "title":{"type":"string","minLength":1},
                                    "prompts":{"type":"array","minItems":1,"items":{"type":"string","minLength":1}}
                                }
                            }
                        }
                    }
                }]
            }));
            }
            let names: Vec<&str> = required.iter().map(|(name, _)| *name).collect();
            let schema = json!({ "type": "object", "properties": properties, "required": names });
            hub_tool(tool, description, schema, false)
        };
    vec![
        tool(
            ChiefTool::Send,
            &format!(
                "Sends a message to a chat of a workspace. Where you steer, it is held {hold} s and then sent; where the owner steers, it becomes a draft that he sends, changes or drops. A chat whose turn runs gets it after that turn."
            ),
            &[CHAT, ("text", "The message: what to do, and what done looks like.")],
            &[],
        ),
        tool(
            ChiefTool::StartWorkspace,
            &format!(
                "Starts a new workspace of a git project, and a chat in it with a first prompt. You steer the new workspace, and its wakes come to this thread. It is held {hold} s first; a wake gives its IDs once it has started."
            ),
            &[("project", "The ID of the project, as overview prints it."), PROMPT],
            &START,
        ),
        tool(
            ChiefTool::StartChat,
            "Starts a new chat in a workspace, with a first prompt. Where the owner steers, it becomes a draft.",
            &[WORKSPACE, PROMPT],
            &START,
        ),
        tool(
            ChiefTool::StopChat,
            "Stops the turn that runs in a chat, where you steer. The prompts that wait in its queue stay.",
            &[CHAT],
            &[],
        ),
        tool(
            ChiefTool::OpenPullRequest,
            &format!("Pushes the branch of a workspace and opens its pull request. {asks}"),
            &[
                WORKSPACE,
                ("title", "The title of the pull request."),
                ("body", "The body of the pull request."),
            ],
            &[],
        ),
        tool(
            ChiefTool::PushBranch,
            &format!("Pushes the branch of a workspace to origin, with no force. {asks}"),
            &[WORKSPACE],
            &[],
        ),
        tool(
            ChiefTool::MergePullRequest,
            &format!("Merges the open pull request of a workspace, with the merge method of its repository. {asks}"),
            &[WORKSPACE],
            &[],
        ),
        tool(
            ChiefTool::ArchiveWorkspace,
            &format!(
                "Archives a workspace: its folder goes, its branch stays, and what git does not hold is kept with the archive. {asks}"
            ),
            &[WORKSPACE],
            &[],
        ),
        tool(
            ChiefTool::SaveIdea,
            "Saves an idea to the owner's Ideas. Its first line is the title.",
            &[("text", "The idea, in the owner's words.")],
            &[],
        ),
    ]
}

// Keep the direct tools' arguments stable. Only an explicit assignment
// object inside the message opts into worker reporting.
fn action_arguments(tool: ChiefTool, mut arguments: Value) -> Result<Value, &'static str> {
    let field = match tool {
        ChiefTool::Send => "text",
        ChiefTool::StartChat | ChiefTool::StartWorkspace => "prompt",
        _ => return Ok(arguments),
    };
    if arguments.get("requires_worker_report").is_some() || arguments.get("requests").is_some() {
        return Err("Put the brief and requests inside the message object.");
    }
    if let Some(assignment) = arguments.get_mut(field).and_then(Value::as_object_mut) {
        let brief = assignment
            .remove("brief")
            .filter(Value::is_string)
            .ok_or("Give the worker a brief.")?;
        let requests = assignment.remove("requests");
        if !assignment.is_empty() {
            return Err("An assignment accepts only brief and requests.");
        }
        arguments[field] = brief;
        arguments["requires_worker_report"] = Value::Bool(true);
        if let Some(requests) = requests {
            arguments["requests"] = requests;
        }
    }
    Ok(arguments)
}

/// Runs one call of `tool` (one of the nine of 5.2) of the thread `chat`.
///
/// `send`, `start_workspace`, `start_chat` and `stop_chat` make an action,
/// by the steps 1 to 3 and 8 of 5.2 and the rules of section 3: the checks,
/// then `HELD` (it runs after `CHIEF_UNDO_WAIT`) or `DRAFT` by the level of
/// the workspace, published with `publish_chief_action`; the tool answers
/// at once. A held action runs by step 4, with `send_prompt_as` and the
/// author `chief`, and ends by step 6 with `ChiefEvent::ActionEnded` and a
/// line for its thread (`chief_wake`).
///
/// `open_pull_request`, `push_branch`, `merge_pull_request` and
/// `archive_workspace` ask the owner in the thread first, with the engine
/// question of the hub and the whole of what will happen in its words:
/// Allow once and Deny only, in every approval mode, whatever the tool
/// states say. `save_idea` saves an idea as the voice agent's does.
///
/// `None`: the call ended (`guard`), and the agent no longer waits.
pub(crate) async fn call(engine: &Engine, tool: ChiefTool, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
    // `chief_tools` offers these tools to a thread only. Asked again here:
    // nothing below runs for a chat that is not one.
    if !engine.is_thread(chat) {
        return refused("Only a thread of Chief has this tool.");
    }
    let arguments = match action_arguments(tool, arguments) {
        Ok(value) => value,
        Err(reason) => return refused(reason),
    };
    let outcome = match tool {
        ChiefTool::Send => tool_send(engine, chat, &arguments).await,
        ChiefTool::StartWorkspace => tool_start_workspace(engine, chat, &arguments).await,
        ChiefTool::StartChat => tool_start_chat(engine, chat, &arguments).await,
        ChiefTool::StopChat => tool_stop_chat(engine, chat, &arguments).await,
        ChiefTool::OpenPullRequest | ChiefTool::PushBranch | ChiefTool::MergePullRequest | ChiefTool::ArchiveWorkspace => {
            return tool_that_asks(engine, tool, chat, &arguments, guard).await;
        }
        ChiefTool::SaveIdea => tool_save_idea(engine, &arguments),
        other => Err(format!("{} is not a tool that acts.", other.name())),
    };
    match outcome {
        Ok(text) => answered(text),
        Err(text) => refused(text),
    }
}

/// Runs beside the engine from its start (5.2 step 7): a `HELD` action
/// whose time passed runs, one whose time is to come runs then, and every
/// `DRAFT` stays, but one whose workspace was archived meanwhile.
pub(crate) fn start(engine: &Engine) {
    tokio::spawn(watch_workspaces(Arc::downgrade(&engine.inner), engine.chief_events()));
    drop_orphan_drafts(engine, None);
    match engine.store(|s| s.open_actions()) {
        Ok(open) => {
            for action in open.iter().filter(|action| action.state() == ActionState::Held) {
                hold(engine, action);
            }
        }
        Err(error) => tracing::error!(%error, "the held actions of Chief could not be read: none runs until the next start"),
    }
}

/// The task of one hold: waits until the clock of the hold says
/// `runs_at_ms`, then runs the action when it is still held. It holds the
/// engine only for the run, so it ends with the engine.
async fn held(engine: Weak<Inner>, mut clock: watch::Receiver<Option<u64>>, action_id: String, runs_at_ms: u64) {
    loop {
        let fixed = *clock.borrow_and_update();
        let now = fixed.unwrap_or_else(now_ms);
        if now >= runs_at_ms {
            break;
        }
        let moved = match fixed {
            // A clock that a test holds moves only when the test moves it.
            Some(_) => clock.changed().await,
            None => tokio::select! {
                moved = clock.changed() => moved,
                _ = tokio::time::sleep(Duration::from_millis(runs_at_ms - now)) => Ok(()),
            },
        };
        if moved.is_err() {
            // The engine is gone, and its clock with it.
            return;
        }
    }
    let Some(inner) = engine.upgrade() else { return };
    run_held(&Engine { inner }, &action_id).await;
}

/// Drops the drafts of a workspace that was archived (5.2 step 5), when the
/// engine publishes it.
async fn watch_workspaces(engine: Weak<Inner>, mut events: broadcast::Receiver<ChiefEvent>) {
    loop {
        let only = match events.recv().await {
            Ok(ChiefEvent::WorkspaceChanged { workspace_id }) => Some(workspace_id),
            Ok(_) => continue,
            // Events were missed: every draft is looked at.
            Err(RecvError::Lagged(_)) => None,
            Err(RecvError::Closed) => return,
        };
        let Some(inner) = engine.upgrade() else { return };
        drop_orphan_drafts(&Engine { inner }, only.as_deref());
    }
}

/// A cause as one sentence for the owner or for Chief: one line, a capital
/// first, a full stop last, at most `EVENT_NAME_MAX_BYTES`.
fn sentence(cause: &str) -> String {
    let line = cause.split_whitespace().collect::<Vec<_>>().join(" ");
    let line = text::head(&line, EVENT_NAME_MAX_BYTES);
    let mut rest = line.chars();
    let mut sentence: String = match rest.next() {
        Some(first) => first.to_uppercase().chain(rest).collect(),
        None => "Bastion gave no reason".to_string(),
    };
    if !sentence.ends_with(['.', '!', '?']) {
        sentence.push('.');
    }
    sentence
}

/// The text of a tool error for an error of the engine.
fn trouble(error: EngineError) -> String {
    sentence(&error.message)
}

/// A name or a title that came from outside, for the words of a question:
/// one line, with no control character.
fn one_line(text: &str) -> String {
    let clean: String = text.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
    clean.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Step 1 of 5.2: the size of a message or of a first prompt.
fn fits(name: &str, words: &str) -> Result<(), String> {
    match words.len() > CHIEF_TEXT_MAX_BYTES {
        true => Err(format!("{name} is at most {CHIEF_TEXT_MAX_BYTES} bytes.")),
        false => Ok(()),
    }
}

/// What an action is, in a line for its thread.
fn what(kind: Kind) -> &'static str {
    match kind {
        Kind::Send => "message",
        Kind::StartWorkspace => "new workspace",
        Kind::StartChat => "new chat",
        Kind::StopChat => "stop",
        Kind::Unspecified => "action",
    }
}

/// "→ project / workspace / chat" of an action (section 1).
fn place_line(action: &pb::ChiefAction) -> String {
    where_line(&action.project_name, &action.workspace_name, &action.chat_title)
}

/// Step 3 of 5.2: the answer of a tool whose action is held. It names where
/// the action goes, and no ID that does not exist yet.
fn held_answer(action: &pb::ChiefAction) -> String {
    let (seconds, place) = (CHIEF_UNDO_WAIT.as_secs(), place_line(action));
    match action.kind() {
        Kind::StartWorkspace => {
            format!("Held {seconds} s, then a new workspace starts in {place}. A wake gives its IDs once it has started.")
        }
        Kind::StartChat => format!("Held {seconds} s, then a new chat starts in {place}. A wake gives its ID once it has started."),
        Kind::StopChat => format!("Held {seconds} s, then the turn of {place} is stopped."),
        Kind::Send | Kind::Unspecified => format!("Held {seconds} s, then sent to {place}."),
    }
}

/// Step 3 of 5.2: the answer of a tool whose action became a draft.
fn draft_answer(action: &pb::ChiefAction) -> String {
    let place = place_line(action);
    match action.kind() {
        Kind::StartChat => format!("{DRAFTED} It is a new chat in {place}."),
        _ => format!("{DRAFTED} It is for {place}."),
    }
}

/// Step 6 of 5.2: the line that tells the thread of `action` how it ended,
/// which and where, with the new IDs of a start. `was`: the state that it
/// left. `None`: an end that wakes nobody, a held message or a held stop
/// that ran. `owner_words`: the owner sent a draft with a text of his own.
/// `archived`: the engine dropped the draft with its workspace.
fn wake_line(action: &pb::ChiefAction, was: ActionState, owner_words: bool, archived: bool) -> Option<String> {
    let (place, what) = (place_line(action), what(action.kind()));
    let first = action.text.trim().lines().next().unwrap_or("");
    let quoted = match first.is_empty() {
        true => String::new(),
        false => format!(" \"{}\"", title_line(first)),
    };
    let ids = match action.kind() {
        Kind::StartWorkspace => format!(" The workspace is {}, its chat {}.", action.workspace_id, action.chat_id),
        Kind::StartChat => format!(" The chat is {}.", action.chat_id),
        _ => String::new(),
    };
    Some(match (action.state(), was) {
        (ActionState::Undone, _) => format!("{place}: the owner undid your {what}{quoted}. It did not run."),
        (ActionState::Dropped, _) if archived => format!("{place}: your draft{quoted} was dropped, its workspace was archived."),
        (ActionState::Dropped, _) => format!("{place}: the owner dropped your draft{quoted}."),
        (ActionState::Failed, _) => format!("{place}: your {what}{quoted} failed. {}", action.problem),
        (ActionState::Done, ActionState::Draft) if owner_words => {
            format!("{place}: the owner sent your draft with words of his own.{ids}")
        }
        (ActionState::Done, ActionState::Draft) => format!("{place}: the owner sent your draft{quoted} as you wrote it.{ids}"),
        (ActionState::Done, _) if !ids.is_empty() => format!("{place}: your {what} started.{ids}"),
        _ => return None,
    })
}

/// 5.2 step 5: only `UNDO` on `HELD`, `SEND` on `DRAFT` and `DROP` on
/// `DRAFT` are decisions.
fn check_pair(state: ActionState, decision: pb::ChiefDecisionKind) -> Result<(), EngineError> {
    use pb::ChiefDecisionKind::{Drop, Send, Undo};
    match (state, decision) {
        (ActionState::Held, Undo) | (ActionState::Draft, Send | Drop) => Ok(()),
        _ => Err(failed(ErrorCode::FailedPrecondition, WRONG_PAIR)),
    }
}

/// True for the event of a prompt that the owner wrote: one that was
/// accepted with an empty author (2.1). The authors `chief`, `bastion`,
/// `cli` and `agent` are not the owner.
fn owner_prompt(event: &pb::AgentEvent) -> bool {
    matches!(&event.body, Some(EventBody::Prompt(prompt)) if prompt.state() == pb::PromptState::Accepted && prompt.author.is_empty())
}

/// The merge method of a repository, from what `gh repo view --json
/// mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed,viewerDefaultMergeMethod`
/// prints: the flag of `gh pr merge` and its words. The default of the
/// repository when its settings allow it, else the first that they allow of
/// squash, merge and rebase. `None`: they allow none, or the text is not
/// that object. Pure.
fn merge_method(json: &str) -> Option<(&'static str, &'static str)> {
    const METHODS: [(&str, &str, &str, &str); 3] = [
        ("SQUASH", "squashMergeAllowed", "--squash", "a squash"),
        ("MERGE", "mergeCommitAllowed", "--merge", "a merge commit"),
        ("REBASE", "rebaseMergeAllowed", "--rebase", "a rebase"),
    ];
    let value: Value = serde_json::from_str(json).ok()?;
    let settings = value.as_object()?;
    let allowed = |key: &str| settings.get(key).and_then(Value::as_bool) == Some(true);
    let default = settings.get("viewerDefaultMergeMethod").and_then(Value::as_str).unwrap_or("");
    METHODS
        .iter()
        .find(|(name, key, ..)| *name == default && allowed(key))
        .or_else(|| METHODS.iter().find(|(_, key, ..)| allowed(key)))
        .map(|(_, _, flag, words)| (*flag, *words))
}

/// The open pull request of `branch` in what `gh pr list --json
/// number,url,isDraft,isCrossRepository,headRefName,title,baseRefName,headRefOid`
/// prints: the one that `pulls::pull_requests_of` takes for the branch, with
/// its title, its base and the commit of its head. `Ok(None)`: the branch
/// has none. Pure.
fn pull_of(json: &str, branch: &str) -> Result<Option<Pull>, EngineError> {
    let Some(taken) = pulls::pull_requests_of(json)?.remove(branch) else {
        return Ok(None);
    };
    let listed: Value = serde_json::from_str(json).map_err(|_| failed(ErrorCode::ToolFailed, pulls::GH_FAILED))?;
    let entry = listed.as_array().and_then(|list| {
        list.iter()
            .find(|entry| entry["number"].as_u64() == Some(u64::from(taken.number)) && entry["headRefName"].as_str() == Some(branch))
    });
    let field = |name: &str| entry.and_then(|entry| entry[name].as_str()).map(one_line).unwrap_or_default();
    Ok(Some(Pull {
        number: taken.number,
        title: field("title"),
        base: field("baseRefName"),
        head: field("headRefOid"),
    }))
}

/// A text of an agent or of GitHub in the words of a question (5.2): one
/// line between double quotes, each `"` and `\` in it escaped as JSON
/// escapes them, so that nothing in it reads as words of Bastion.
fn quoted(text: &str) -> String {
    Value::from(one_line(text)).to_string()
}

/// `commit 1a2b3c4 "Add the login"`; with no subject (a commit that the
/// workspace does not have), `commit <whole sha>`.
fn commit_words(commit: &Commit) -> String {
    match &commit.subject {
        Some(subject) => format!("commit {} {}", commit.short, quoted(subject)),
        None => format!("commit {}", commit.sha),
    }
}

/// " Its open PR #42 "Fix the login" merges into main." or nothing.
fn pull_words(pull: Option<&Pull>) -> String {
    match pull {
        Some(pull) => format!(" Its open PR #{} {} merges into {}.", pull.number, quoted(&pull.title), pull.base),
        None => String::new(),
    }
}

/// The body of a new pull request in the words of its question, after
/// `before` bytes of words: in a fence that nothing in it can close
/// (`talk_todo_pr::fenced`), cut with a line that says so where the words
/// would pass `EVENT_TEXT_MAX_BYTES`, the size of the words of a question.
fn body_words(before: usize, body: &str) -> String {
    if body.trim().is_empty() {
        return " Its body is empty.".to_string();
    }
    let mut max = body.len();
    loop {
        let cut = text::head(body, max);
        let note = match cut.len() < body.len() {
            true => format!("\n… cut: the body has {} bytes.", body.len()),
            false => String::new(),
        };
        let words = format!(" Its body:\n{}{note}", fenced(cut));
        let over = (before + words.len()).saturating_sub(EVENT_TEXT_MAX_BYTES);
        if over == 0 || max == 0 {
            return words;
        }
        max = max.saturating_sub(over);
    }
}

/// The words of the question of `push_branch`.
fn push_words(place: &Place, commit: &Commit, pull: Option<&Pull>) -> String {
    format!(
        "Push the branch {} of {} / {} to origin at {}, with no force.{}",
        place.workspace.branch,
        place.project.name,
        place.workspace.name,
        commit_words(commit),
        pull_words(pull)
    )
}

/// The words of the question of `open_pull_request`.
fn open_words(place: &Place, commit: &Commit, title: &str, body: &str, pull: Option<&Pull>) -> String {
    let (project, workspace, branch) = (&place.project.name, &place.workspace.name, &place.workspace.branch);
    let commit = commit_words(commit);
    match pull {
        Some(_) => format!(
            "Push the branch {branch} of {project} / {workspace} to origin at {commit}, with no force.{} No new pull request is opened.",
            pull_words(pull)
        ),
        None => {
            let words = format!(
                "Open a pull request {} for the branch {branch} of {project} / {workspace} at {commit} into {}. The branch is pushed to origin first, with no force.",
                quoted(title),
                place.project.settings.base_branch
            );
            let body = body_words(words.len(), body);
            words + &body
        }
    }
}

/// The words of the question of `merge_pull_request`: its title, the
/// commit of its head and the branch that it merges into.
fn merge_words(place: &Place, pull: &Pull, commit: &Commit, method: &str) -> String {
    format!(
        "Merge PR #{} {} of {} / {} (branch {}, {}) into {}, with {method}.",
        pull.number,
        quoted(&pull.title),
        place.project.name,
        place.workspace.name,
        place.workspace.branch,
        commit_words(commit),
        pull.base
    )
}

/// What moved between the pull request that a question named and the one
/// of now, in a few words for Chief: closed, another one, another base or
/// another head (5.2). A new title is no move. `None`: nothing.
fn pull_moved(was: Option<&Pull>, now: Option<&Pull>) -> Option<String> {
    let (was, now) = match (was, now) {
        (None, None) => return None,
        (Some(was), None) => return Some(format!("PR #{} is no longer open", was.number)),
        (None, Some(now)) => return Some(format!("the branch has the open PR #{} now", now.number)),
        (Some(was), Some(now)) => (was, now),
    };
    if was.number != now.number {
        return Some(format!("PR #{} is no longer open, and PR #{} is", was.number, now.number));
    }
    if was.base != now.base {
        return Some(format!("PR #{} merges into {} now, not {}", now.number, now.base, was.base));
    }
    (was.head != now.head).then(|| format!("the head of PR #{} is {} now, not {}", now.number, now.head, was.head))
}

/// The answer to Chief of a tool that asked, when something that its
/// question named moved after the question: nothing was done.
fn not_done(done: &str, moved: &str) -> String {
    format!("Nothing was {done}: since the question, {moved}. Ask the owner again with what is true now.")
}

/// Why git does not hold an entry of an archive preview.
fn lost_why(why: pb::LostWhy) -> &'static str {
    match why {
        pb::LostWhy::TooLarge => "too large for a checkpoint",
        pb::LostWhy::Ignored => "ignored by git",
        pb::LostWhy::ChangedCopy => "a copied file that changed",
        pb::LostWhy::NestedRepo => "a repository of its own",
        pb::LostWhy::ChangedBytes => "git would change its bytes",
        pb::LostWhy::Unspecified => "not in git",
    }
}

/// The words of the question of `archive_workspace`: the workspace, then
/// what `preview_archive` says would be lost, which this archive keeps, then
/// what it stops. At most `EVENT_TEXT_MAX_BYTES`, the size of the words of
/// a question: the entries that do not fit are counted, never cut away
/// without a word. Pure.
fn archive_words(place: &Place, preview: &pb::ArchivePreview) -> String {
    let head = format!(
        "Archive {} / {} (branch {}): its folder is removed, and its branch stays.",
        place.project.name, place.workspace.name, place.workspace.branch
    );
    let count = |count: usize, one: &str, many: &str| match count {
        0 => String::new(),
        1 => format!(" 1 {one}."),
        count => format!(" {count} {many}."),
    };
    let tail = format!(
        "{}{}",
        count(
            preview.running_chats.len(),
            "chat with a turn that runs is stopped",
            "chats with a turn that runs are stopped"
        ),
        count(preview.live_terminals.len(), "terminal is closed", "terminals are closed")
    );
    if preview.lost.is_empty() {
        return format!("{head} Nothing would be lost: git holds its files, or a build makes them again.{tail}");
    }
    let mut words = format!("{head} Git does not hold these, and the archive keeps them:");
    // What is said when entries are left out, at its longest.
    let rest_of = |left: u64, bytes: u64| format!(" and {left} more ({bytes} bytes)");
    let room = EVENT_TEXT_MAX_BYTES.saturating_sub(tail.len() + rest_of(u64::MAX, u64::MAX).len() + 1);
    let mut entries = preview.lost.iter();
    let (mut left, mut left_bytes, mut said) = (0u64, 0u64, 0usize);
    for lost in entries.by_ref() {
        let entry = match lost.count {
            // The entry of `preview_archive` for the rest of a long list.
            count if count > 0 => {
                left += u64::from(count);
                left_bytes += lost.bytes;
                continue;
            }
            _ => format!(
                "{} {} ({} bytes, {})",
                if said == 0 { "" } else { ";" },
                one_line(&lost.path),
                lost.bytes,
                lost_why(lost.why())
            ),
        };
        if words.len() + entry.len() > room {
            left += 1;
            left_bytes += lost.bytes;
            break;
        }
        words.push_str(&entry);
        said += 1;
    }
    for lost in entries {
        left += u64::from(lost.count.max(1));
        left_bytes += lost.bytes;
    }
    if left > 0 {
        words.push_str(&rest_of(left, left_bytes));
    }
    format!("{words}.{tail}")
}

/// Takes an action for one change. `None`: another task changes it now.
fn take(engine: &Engine, action_id: &str) -> Option<Taken> {
    lock(&engine.inner.chief.act.taken).insert(action_id.to_string()).then(|| Taken {
        engine: engine.clone(),
        action_id: action_id.to_string(),
        kept: false,
    })
}

/// The workspace that a tool names, with its project (5.2 step 1,
/// section 3 rule 8): one that exists, is not Chief's own, and is not
/// archived. `Err`: the text of the tool error.
fn place_of(engine: &Engine, workspace_id: &str) -> Result<Place, String> {
    let Some(workspace) = engine.store(|s| s.workspace(workspace_id)).map_err(trouble)? else {
        return Err(unknown_id("workspace", workspace_id));
    };
    let project = engine.project(&workspace.project_id).map_err(trouble)?;
    if project.chief {
        return Err(OWN_WORKSPACE.to_string());
    }
    let place = Place { project, workspace };
    engine
        .not_archived(&place.workspace)
        .map_err(|error| format!("{} takes no action: {}.", place.line(), error.message))?;
    Ok(place)
}

/// The chat that a tool names, with its workspace, as `place_of`.
fn place_of_chat(engine: &Engine, chat_id: &str) -> Result<(ChatRow, Place), String> {
    let Some(chat) = engine.store(|s| s.chat(chat_id)).map_err(trouble)? else {
        return Err(unknown_id("chat", chat_id));
    };
    let place = place_of(engine, &chat.workspace_id)?;
    Ok((chat, place))
}

/// The agent, the model and the effort of a start, checked as
/// `create_chat` checks them, so that no action is held for a chat that
/// cannot start.
fn start_of(engine: &Engine, arguments: &Value) -> Result<Start, String> {
    let read = |name: &str| optional_argument(arguments, name).map(|value| value.unwrap_or_default().to_string());
    let start = Start {
        agent: read("agent")?,
        model: read("model")?,
        effort: read("effort")?,
    };
    if !start.agent.is_empty() && engine.store(|s| s.agent(&start.agent)).map_err(trouble)?.is_none() {
        return Err(format!("No agent {}.", text::head(&start.agent, EVENT_NAME_MAX_BYTES)));
    }
    check_model(&start.model).map_err(trouble)?;
    check_argument("the effort", &start.effort).map_err(trouble)?;
    Ok(start)
}

/// A new action of the thread `thread`, with no state yet.
fn new_action(thread: &pb::Chat, kind: Kind, project: &ProjectRow, words: &str) -> pb::ChiefAction {
    pb::ChiefAction {
        action_id: new_id(),
        thread_id: thread.chat_id.clone(),
        kind: kind as i32,
        project_id: project.project_id.clone(),
        project_name: project.name.clone(),
        text: words.to_string(),
        ..Default::default()
    }
}

/// Steps 2, 3 and 8 of 5.2: stores and publishes a new action, `HELD`
/// with its task when `held`, else a `DRAFT`, and gives the answer of
/// its tool. No await from the store to the task: a stored held action
/// always has its task.
async fn make(
    engine: &Engine,
    action: pb::ChiefAction,
    held: bool,
    arguments: &Value,
    making: tokio::sync::OwnedMutexGuard<()>,
) -> Result<String, String> {
    let arguments = arguments.clone();
    engine
        .store_blocking(move |engine| {
            // Cancellation must leave the level lock in place until the hold is scheduled.
            let _making = making;
            Ok(make_action(engine, action, held, &arguments))
        })
        .await
        .map_err(trouble)?
}

fn make_action(engine: &Engine, mut action: pb::ChiefAction, held: bool, arguments: &Value) -> Result<String, String> {
    action.created_ms = engine.inner.chief.act.now();
    if held {
        action.state = ActionState::Held as i32;
        action.runs_at_ms = action.created_ms + CHIEF_UNDO_WAIT.as_millis() as u64;
    } else {
        let open = engine.store(|s| s.open_actions()).map_err(trouble)?;
        if open.iter().filter(|open| open.state() == ActionState::Draft).count() >= CHIEF_DRAFTS_MAX {
            return Err(TOO_MANY_DRAFTS.to_string());
        }
        action.state = ActionState::Draft as i32;
    }
    let marker = if action.kind() == Kind::StopChat {
        None
    } else {
        super::worker_report::mark(&mut action, arguments)?
    };
    engine
        .publish_action_with_requests(&action, arguments, marker.as_deref())
        .map_err(trouble)?;
    if held {
        hold(engine, &action);
    }
    tracing::info!(action = %action.action_id, kind = ?action.kind(), state = ?action.state(), thread = %action.thread_id, "Chief made an action");
    Ok(match held {
        true => held_answer(&action),
        false => draft_answer(&action),
    })
}

/// Starts the task of the hold of a `HELD` action.
fn hold(engine: &Engine, action: &pb::ChiefAction) {
    tokio::spawn(held(
        Arc::downgrade(&engine.inner),
        engine.inner.chief.act.clock.subscribe(),
        action.action_id.clone(),
        action.runs_at_ms,
    ));
}

/// `send`: an action `SEND` to a chat.
async fn tool_send(engine: &Engine, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
    let (chat_id, words) = (argument(arguments, "chat")?, argument(arguments, "text")?);
    fits("text", words)?;
    let making = engine.inner.chief.act.making.clone().lock_owned().await;
    let (chat, place) = place_of_chat(engine, chat_id)?;
    if !may_send(engine, &place.workspace.workspace_id).await.map_err(trouble)? {
        return Err(format!(
            "Ask the owner: you sent {CHIEF_STEER_SENDS_MAX} messages here with no word from him."
        ));
    }
    let action = pb::ChiefAction {
        workspace_id: place.workspace.workspace_id.clone(),
        workspace_name: place.workspace.name.clone(),
        chat_id: chat.chat_id,
        chat_title: chat.title,
        ..new_action(thread, Kind::Send, &place.project, words)
    };
    make(
        engine,
        action,
        level_of(&place.workspace) == pb::WorkspaceLevel::ChiefSteers,
        arguments,
        making,
    )
    .await
}

/// `start_workspace`: an action `START_WORKSPACE`, always held: it
/// changes no workspace of the owner.
async fn tool_start_workspace(engine: &Engine, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
    let (project_id, words) = (argument(arguments, "project")?, argument(arguments, "prompt")?);
    fits("prompt", words)?;
    let start = start_of(engine, arguments)?;
    let Some(project) = engine.store(|s| s.project(project_id)).map_err(trouble)? else {
        return Err(unknown_id("project", project_id));
    };
    if project.chief {
        return Err(OWN_WORKSPACE.to_string());
    }
    if project.kind != pb::ProjectKind::Git {
        return Err(format!(
            "{} is a plain folder: it has one workspace, and it cannot get more.",
            where_line(&project.name, "", "")
        ));
    }
    let making = engine.inner.chief.act.making.clone().lock_owned().await;
    let action = pb::ChiefAction {
        agent: start.agent,
        model: start.model,
        effort: start.effort,
        ..new_action(thread, Kind::StartWorkspace, &project, words)
    };
    make(engine, action, true, arguments, making).await
}

/// `start_chat`: an action `START_CHAT` in a workspace.
async fn tool_start_chat(engine: &Engine, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
    let (workspace_id, words) = (argument(arguments, "workspace")?, argument(arguments, "prompt")?);
    fits("prompt", words)?;
    let start = start_of(engine, arguments)?;
    let making = engine.inner.chief.act.making.clone().lock_owned().await;
    let place = place_of(engine, workspace_id)?;
    let action = pb::ChiefAction {
        workspace_id: place.workspace.workspace_id.clone(),
        workspace_name: place.workspace.name.clone(),
        agent: start.agent,
        model: start.model,
        effort: start.effort,
        ..new_action(thread, Kind::StartChat, &place.project, words)
    };
    make(
        engine,
        action,
        level_of(&place.workspace) == pb::WorkspaceLevel::ChiefSteers,
        arguments,
        making,
    )
    .await
}

/// `stop_chat`: an action `STOP_CHAT`, where Chief steers only.
async fn tool_stop_chat(engine: &Engine, thread: &pb::Chat, arguments: &Value) -> Result<String, String> {
    let chat_id = argument(arguments, "chat")?;
    let making = engine.inner.chief.act.making.clone().lock_owned().await;
    let (chat, place) = place_of_chat(engine, chat_id)?;
    if level_of(&place.workspace) != pb::WorkspaceLevel::ChiefSteers {
        return Err(OWNER_STEERS.to_string());
    }
    let action = pb::ChiefAction {
        workspace_id: place.workspace.workspace_id.clone(),
        workspace_name: place.workspace.name.clone(),
        chat_id: chat.chat_id,
        chat_title: chat.title,
        ..new_action(thread, Kind::StopChat, &place.project, "")
    };
    make(engine, action, true, arguments, making).await
}

/// `save_idea`: an idea in Ideas, as the voice agent's `save_idea`
/// saves one. Its title is the first line of the text.
fn tool_save_idea(engine: &Engine, arguments: &Value) -> Result<String, String> {
    let words = argument(arguments, "text")?;
    if words.len() > IDEA_TEXT_MAX_BYTES {
        return Err(format!("text is at most {IDEA_TEXT_MAX_BYTES} bytes."));
    }
    let title = text::head(words.trim().lines().next().unwrap_or("").trim(), IDEA_TITLE_MAX_BYTES).trim();
    if title.is_empty() {
        return Err("An idea needs words.".to_string());
    }
    let now = now_ms();
    let idea = pb::Idea {
        idea_id: new_id(),
        title: title.to_string(),
        // A text that is its title alone has no body.
        body: if words.trim() == title { String::new() } else { words.to_string() },
        source: "typed".to_string(),
        created_ms: i64::try_from(now).unwrap_or(i64::MAX),
        ..Default::default()
    };
    match engine.store(|s| s.save_idea(&idea, now)) {
        Ok(_) => Ok("Saved to Ideas.".to_string()),
        Err(error) => {
            tracing::error!(%error, "an idea of Chief was not saved");
            Err("The idea was not saved.".to_string())
        }
    }
}

/// Rule 7 of section 3: true when Chief may send one more message into
/// the workspace. Fewer than `CHIEF_STEER_SENDS_MAX` of its messages
/// count: those that are held, and those that ran since the newest
/// prompt of the owner in a chat of the workspace. All of it is read
/// from the store and from the stored events of the chats, so the count
/// is the same after a restart.
async fn may_send(engine: &Engine, workspace_id: &str) -> Result<bool, EngineError> {
    let sends: Vec<pb::ChiefAction> = engine
        .store(|s| s.actions_of_workspace(workspace_id))?
        .into_iter()
        .filter(|action| action.kind() == Kind::Send)
        .collect();
    let held = sends.iter().filter(|action| action.state() == ActionState::Held).count();
    if held >= CHIEF_STEER_SENDS_MAX {
        return Ok(false);
    }
    let mut ran: Vec<&pb::ChiefAction> = sends.iter().filter(|action| action.state() == ActionState::Done).collect();
    ran.sort_by_key(|action| std::cmp::Reverse(action.ended_ms));
    ran.truncate(CHIEF_STEER_SENDS_MAX);
    // When the prompt of each was accepted, on the clock of the chats.
    let mut accepted = Vec::new();
    for action in ran {
        match engine.store(|s| s.chat_prompt(&action.chat_id, &action.action_id))? {
            // A draft that the owner sent with his own words is his word.
            Some(prompt) if prompt.author.is_empty() => {}
            Some(prompt) => accepted.push(prompt.accepted_ms),
            None => accepted.push(action.ended_ms),
        }
    }
    if held + accepted.len() < CHIEF_STEER_SENDS_MAX {
        return Ok(true);
    }
    accepted.sort_unstable_by_key(|ms| std::cmp::Reverse(*ms));
    // A prompt of the owner at or after this one leaves fewer than the limit.
    let since = accepted[CHIEF_STEER_SENDS_MAX - held - 1];
    // The events before the oldest of them never count again.
    let floor = accepted.last().copied().unwrap_or(since);
    Ok(owner_wrote_ms(engine, workspace_id, floor).await? >= since)
}

/// When the owner last wrote in a chat of the workspace, at or after
/// `floor_ms`; 0 when he did not. It reads the stored events of the
/// chats that it has not read yet, newest first, down to `floor_ms`.
async fn owner_wrote_ms(engine: &Engine, workspace_id: &str, floor_ms: u64) -> Result<u64, EngineError> {
    let chats = engine.store(|s| s.chats_of(workspace_id))?;
    let read: HashMap<String, u64> = lock(&engine.inner.chief.act.owners)
        .get(workspace_id)
        .map(|known| known.read.clone())
        .unwrap_or_default();
    let (mut wrote_ms, mut now_read) = (0u64, HashMap::new());
    for chat in chats {
        let upto = read.get(&chat.chat_id).copied().unwrap_or(0);
        let (mut before, mut whole) = (chat.last_seq + 1, true);
        'pages: while before > upto + 1 {
            let ask = pb::ReadEvents {
                chat_id: chat.chat_id.clone(),
                before_seq: before,
            };
            let page = match engine.read_events(ask).await {
                Ok(page) => page,
                Err(error) => {
                    // Counted as no word of the owner, and read again at the next call.
                    tracing::warn!(%error, chat = %chat.chat_id, "the events of a chat could not be read for the count of Chief's messages");
                    whole = false;
                    break;
                }
            };
            for event in page.events.iter().rev() {
                if event.seq <= upto || event.ts_ms < floor_ms {
                    break 'pages;
                }
                if owner_prompt(event) {
                    wrote_ms = wrote_ms.max(event.ts_ms);
                    break 'pages;
                }
            }
            if page.first_seq >= before {
                break;
            }
            before = page.first_seq;
        }
        if whole {
            now_read.insert(chat.chat_id, chat.last_seq);
        }
    }
    let mut owners = lock(&engine.inner.chief.act.owners);
    let known = owners.entry(workspace_id.to_string()).or_default();
    known.wrote_ms = known.wrote_ms.max(wrote_ms);
    for (chat_id, seq) in now_read {
        let read = known.read.entry(chat_id).or_default();
        *read = (*read).max(seq);
    }
    Ok(known.wrote_ms)
}

/// The end of a hold (5.2 step 4): runs the action when it is still
/// held and nobody else changes it.
async fn run_held(engine: &Engine, action_id: &str) {
    // An engine that stops runs nothing more: the action stays held,
    // and the next start runs it (step 7).
    if engine.registry().is_shutting_down() || engine.chats_stopping() {
        return;
    }
    let Some(taken) = take(engine, action_id) else { return };
    let action = match engine.store(|s| s.chief_action(action_id)) {
        Ok(Some(action)) if action.state() == ActionState::Held => action,
        // The owner undid it.
        Ok(_) => return,
        Err(error) => {
            tracing::error!(%error, action = action_id, "a held action of Chief could not be read: it runs at the next start");
            return;
        }
    };
    let ended = run_action(engine, action, AUTHOR_CHIEF, true).await;
    if let Err(error) = end(engine, taken, &ended, ActionState::Held, false, false) {
        tracing::error!(%error, action = action_id, "the end of an action of Chief could not be stored");
    }
}

/// Runs an action to `DONE` with `ended_ms`, or to `FAILED` with its
/// problem. `held`: it comes from its hold, so the level is read again.
async fn run_action(engine: &Engine, mut action: pb::ChiefAction, author: &str, held: bool) -> pb::ChiefAction {
    let outcome = action_steps(engine, &mut action, author, held).await;
    action.ended_ms = engine.inner.chief.act.now();
    match outcome {
        Ok(()) => action.state = ActionState::Done as i32,
        Err(error) => {
            tracing::warn!(%error, action = %action.action_id, kind = ?action.kind(), "an action of Chief failed");
            action.state = ActionState::Failed as i32;
            action.problem = sentence(&error.message);
        }
    }
    action
}

/// What an action does (5.2 step 4). A start makes its workspace first.
/// Then, under `making`, the workspace is read again and the action acts:
/// an archived one takes nothing (section 3 rule 8), and a held action
/// needs "Chief steers" still, since the owner may have taken the
/// workspace back while it was held, or while a new one got ready. So a
/// change of level comes before the read or after the act, never between.
/// A draft that the owner sends needs no level: his Send is the yes.
async fn action_steps(engine: &Engine, action: &mut pb::ChiefAction, author: &str, held: bool) -> Result<(), EngineError> {
    let kind = action.kind();
    let no_kind = || EngineError::internal("an action of Chief", "it has no kind");
    match kind {
        Kind::Unspecified => return Err(no_kind()),
        // Not under `making`: the wait until it is ready may be long.
        Kind::StartWorkspace => new_workspace(engine, action).await?,
        Kind::Send | Kind::StartChat | Kind::StopChat => {}
    }
    let _one = engine.inner.chief.act.making.lock().await;
    let workspace = engine.workspace(&action.workspace_id)?;
    engine.not_archived(&workspace)?;
    if held && level_of(&workspace) != pb::WorkspaceLevel::ChiefSteers {
        return Err(failed(ErrorCode::FailedPrecondition, OWNER_STEERS));
    }
    match kind {
        Kind::Send => say(engine, action, author).await,
        Kind::StopChat => {
            // 5.2: stored as started before it runs. An interrupt cannot be
            // known to have run, so an engine killed after it must not run
            // it again at its start: the turn then would be another one.
            let started = pb::ChiefAction {
                state: ActionState::Done as i32,
                ended_ms: engine.inner.chief.act.now(),
                ..action.clone()
            };
            engine.store(|s| s.put_chief_action(&started))?;
            let stop = pb::InterruptChat {
                chat_id: action.chat_id.clone(),
                cancel_queued: false,
            };
            engine.interrupt_chat(stop).await?;
            engine.crash_point("chief:stopped").await;
            Ok(())
        }
        Kind::StartWorkspace | Kind::StartChat => new_chat(engine, action, author).await,
        Kind::Unspecified => Err(no_kind()),
    }
}

/// The prompt of an action, with its author. Its prompt ID is the ID of
/// the action: a second run of the action is the repeat of a prompt,
/// which changes nothing.
async fn say(engine: &Engine, action: &pb::ChiefAction, author: &str) -> Result<(), EngineError> {
    super::worker_report::dispatch(engine, action, author)?;
    let send = pb::SendPrompt {
        steer: false,
        chat_id: action.chat_id.clone(),
        prompt_id: action.action_id.clone(),
        blocks: vec![pb::PromptBlock {
            block: Some(Block::Text(action.text.clone())),
        }],
    };
    engine.send_prompt_as(send, author).await.map(|_| ())
}

/// Saves what an action became while it runs: the workspace and the
/// chat of a start, as soon as they exist. A failure goes to the log,
/// and the run goes on.
fn save(engine: &Engine, action: &pb::ChiefAction) {
    if let Err(error) = engine.publish_chief_action(action) {
        tracing::error!(%error, action = %action.action_id, "an action of Chief could not be saved while it ran");
    }
}

/// The workspace of a `START_WORKSPACE` (section 3 rule 1): a new one
/// at "Chief steers" with the thread of the action, then the wait until
/// it is ready. One that the action holds already is only waited for:
/// its level is the owner's from then on.
async fn new_workspace(engine: &Engine, action: &mut pb::ChiefAction) -> Result<(), EngineError> {
    if action.workspace_id.is_empty() {
        // Under `making`: a level that the owner gives the new workspace
        // comes after this one, never under it.
        let _one = engine.inner.chief.act.making.lock().await;
        let create = pb::CreateWorkspace {
            group_id: String::new(),
            project_id: action.project_id.clone(),
            start: None,
        };
        let made = engine.create_workspace(create).await?;
        action.workspace_id = made.workspace_id.clone();
        // In one call of the store: the level is set with the action
        // that knows its workspace, so no second run sets it again.
        let stored: &pb::ChiefAction = action;
        engine.store(|s| {
            s.set_workspace_level(&made.workspace_id, pb::WorkspaceLevel::ChiefSteers)?;
            s.set_chief_thread(&made.workspace_id, &stored.thread_id)?;
            s.put_chief_action(stored)
        })?;
        publish_level(engine, &made.workspace_id)?;
        save(engine, action);
    }
    action.workspace_name = ready_workspace(engine, &action.workspace_id).await?.name;
    Ok(())
}

/// Waits up to `BUILD_READY_WAIT` until a workspace is ready, and gives
/// it. The events are taken before the first look, so no change passes
/// unseen.
async fn ready_workspace(engine: &Engine, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
    let mut events = engine.registry().subscribe_host().events;
    let ready = async {
        loop {
            let Some(workspace) = engine.store(|s| s.workspace(workspace_id))? else {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    "the workspace was removed before it was ready",
                ));
            };
            match workspace.state() {
                pb::WorkspaceState::Ready => return Ok(workspace),
                pb::WorkspaceState::Creating => {}
                pb::WorkspaceState::Failed => {
                    let cause = workspace.error.map(|error| error.message).unwrap_or_default();
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        format!("the workspace could not be made: {cause}"),
                    ));
                }
                _ => return Err(failed(ErrorCode::FailedPrecondition, "the workspace is not ready")),
            }
            loop {
                match events.recv().await {
                    Ok((_, Event::WorkspaceUpserted(changed))) if changed.workspace_id == workspace_id => break,
                    Ok((_, Event::WorkspaceRemoved(gone))) if gone.id == workspace_id => break,
                    Ok(_) => {}
                    // Events were missed: the store holds the state of now.
                    Err(RecvError::Lagged(_)) => break,
                    Err(RecvError::Closed) => return Err(EngineError::new(ErrorCode::ShuttingDown, "the engine stops")),
                }
            }
        }
    };
    tokio::time::timeout(BUILD_READY_WAIT, ready).await.unwrap_or_else(|_| {
        Err(failed(
            ErrorCode::FailedPrecondition,
            format!("the workspace was not ready after {} minutes", BUILD_READY_WAIT.as_secs() / 60),
        ))
    })
}

/// The chat of a start and its first prompt. A chat that the action
/// holds already is not made again.
async fn new_chat(engine: &Engine, action: &mut pb::ChiefAction, author: &str) -> Result<(), EngineError> {
    if action.chat_id.is_empty() {
        let create = pb::CreateChat {
            workspace_id: action.workspace_id.clone(),
            account: String::new(),
            model: action.model.clone(),
            effort: action.effort.clone(),
            agent: action.agent.clone(),
        };
        action.chat_id = engine.create_chat(create).await?.chat_id;
        save(engine, action);
    }
    say(engine, action, author).await?;
    // The title that its first prompt gave the chat.
    action.chat_title = engine
        .store(|s| s.chat(&action.chat_id))?
        .map(|chat| chat.title)
        .unwrap_or_default();
    Ok(())
}

/// Stores and publishes the last state of an action, tells the cards
/// (`ChiefEvent::ActionEnded`) and wakes its thread (5.2 step 6). `was`:
/// the state that it left. When the store refuses, nothing is told; an
/// action that ran is then kept from every other change.
fn end(
    engine: &Engine,
    taken: Taken,
    action: &pb::ChiefAction,
    was: ActionState,
    owner_words: bool,
    archived: bool,
) -> Result<(), EngineError> {
    if let Err(error) = engine.publish_chief_action(action) {
        if matches!(action.state(), ActionState::Done | ActionState::Failed) {
            taken.keep();
        }
        return Err(error);
    }
    drop(taken);
    engine.chief_event(ChiefEvent::ActionEnded {
        action_id: action.action_id.clone(),
    });
    if let Some(line) = wake_line(action, was, owner_words, archived) {
        engine.chief_wake(&action.thread_id, &line);
    }
    Ok(())
}

/// True when the workspace of a draft was archived: its draft is dropped
/// (5.2 step 5). A workspace that is not there, and a store that cannot be
/// read, drop nothing: such a draft stays the owner's to drop.
fn workspace_archived(engine: &Engine, workspace_id: &str) -> bool {
    match engine.store(|s| s.workspace(workspace_id)) {
        Ok(workspace) => workspace.is_some_and(|workspace| workspace.state() == pb::WorkspaceState::Archived),
        Err(error) => {
            tracing::error!(%error, workspace = workspace_id, "the workspace of a draft of Chief could not be read");
            false
        }
    }
}

/// Drops a draft with its workspace. The action is taken already.
fn drop_draft(engine: &Engine, taken: Taken, mut action: pb::ChiefAction) -> Result<pb::ChiefAction, EngineError> {
    action.state = ActionState::Dropped as i32;
    action.ended_ms = engine.inner.chief.act.now();
    end(engine, taken, &action, ActionState::Draft, false, true)?;
    Ok(action)
}

/// Drops each draft whose workspace was archived (5.2 step 5). `only`:
/// the drafts of this workspace; `None`: every draft.
fn drop_orphan_drafts(engine: &Engine, only: Option<&str>) {
    let open = match engine.store(|s| s.open_actions()) {
        Ok(open) => open,
        Err(error) => {
            tracing::error!(%error, "the drafts of Chief could not be read");
            return;
        }
    };
    let drafts = open.into_iter().filter(|action| {
        action.state() == ActionState::Draft
            && only.is_none_or(|only| action.workspace_id == only)
            && workspace_archived(engine, &action.workspace_id)
    });
    for draft in drafts {
        let Some(taken) = take(engine, &draft.action_id) else { continue };
        // Read again, now that nobody else changes it.
        let dropped = match engine.store(|s| s.chief_action(&draft.action_id)) {
            Ok(Some(action)) if action.state() == ActionState::Draft => drop_draft(engine, taken, action),
            Ok(_) => continue,
            Err(error) => Err(error),
        };
        if let Err(error) = dropped {
            tracing::error!(%error, action = %draft.action_id, "a draft of an archived workspace could not be dropped");
        }
    }
}

/// Publishes the level and the thread of Chief that the store holds for
/// a workspace, on the workspace as it was published last, and answers
/// it. Nothing else of the workspace changes, so a step of the
/// workspace that runs beside never sees its own fields go back. In the
/// line of `publish_workspace`: the read and the publish are one step.
fn publish_level(engine: &Engine, workspace_id: &str) -> Result<pb::Workspace, EngineError> {
    let published = {
        let _line = engine.inner.chief.act.publish_line();
        let stored = engine.workspace(workspace_id)?;
        let mut published = stored.clone();
        engine.registry().publish(|snapshot| {
            match snapshot
                .workspaces
                .iter_mut()
                .find(|shown| shown.workspace_id == stored.workspace_id)
            {
                Some(shown) => {
                    shown.level = stored.level;
                    shown.chief_thread_id.clone_from(&stored.chief_thread_id);
                    published = shown.clone();
                }
                None => snapshot.workspaces.push(stored.clone()),
            }
            Some(Event::WorkspaceUpserted(published.clone()))
        });
        published
    };
    engine.chief_event(ChiefEvent::WorkspaceChanged {
        workspace_id: workspace_id.to_string(),
    });
    Ok(published)
}

/// The newest thread of Chief (section 3 rule 3). Chief's project and a
/// thread are made when there is none.
async fn newest_thread(engine: &Engine) -> Result<String, EngineError> {
    let home = match engine.chief_home()? {
        Some(home) => home,
        None => engine.open_chief().await?,
    };
    // `chats_of` gives them in the order of their making.
    if let Some(newest) = engine.store(|s| s.chats_of(&home.workspace_id))?.pop() {
        return Ok(newest.chat_id);
    }
    let create = pb::CreateChat {
        workspace_id: home.workspace_id,
        ..Default::default()
    };
    Ok(engine.create_chat(create).await?.chat_id)
}

async fn decide_action(engine: &Engine, decide: pb::DecideChiefAction) -> Result<pb::ChiefAction, EngineError> {
    use pb::ChiefDecisionKind::{Drop, Send, Undo};
    let decision = match pb::ChiefDecisionKind::try_from(decide.decision) {
        Ok(decision @ (Undo | Send | Drop)) => decision,
        _ => return Err(EngineError::invalid("decision must be UNDO, SEND or DROP")),
    };
    let stored = || {
        engine
            .store(|s| s.chief_action(&decide.action_id))?
            .ok_or_else(|| EngineError::not_found(format!("no action {}", text::head(&decide.action_id, EVENT_NAME_MAX_BYTES))))
    };
    check_pair(stored()?.state(), decision)?;
    let Some(taken) = take(engine, &decide.action_id) else {
        return Err(failed(ErrorCode::FailedPrecondition, TAKEN));
    };
    // Read again, now that nobody else changes it.
    let mut action = stored()?;
    check_pair(action.state(), decision)?;
    let now = engine.inner.chief.act.now();
    match decision {
        Undo => {
            let held = action.clone();
            action.state = ActionState::Undone as i32;
            action.ended_ms = now;
            if let Err(error) = end(engine, taken, &action, ActionState::Held, false, false) {
                // Still held in the store, and its task may have found it
                // taken: a new task runs it, as if no undo had come.
                hold(engine, &held);
                return Err(error);
            }
            Ok(action)
        }
        Drop => {
            action.state = ActionState::Dropped as i32;
            action.ended_ms = now;
            end(engine, taken, &action, ActionState::Draft, false, false)?;
            Ok(action)
        }
        _ => {
            if workspace_archived(engine, &action.workspace_id) {
                return drop_draft(engine, taken, action);
            }
            // Being archived or restored, moved, or gone: the draft stays.
            engine.not_archived(&engine.workspace(&action.workspace_id)?)?;
            let owner_words = match decide.text {
                Some(words) if words != action.text => {
                    if words.is_empty() || words.len() > CHIEF_TEXT_MAX_BYTES {
                        return Err(EngineError::invalid(format!("text is 1 to {CHIEF_TEXT_MAX_BYTES} bytes")));
                    }
                    action.text = words;
                    true
                }
                _ => false,
            };
            // The owner's words have no author; Chief's keep Chief's.
            let author = if owner_words { "" } else { AUTHOR_CHIEF };
            let ended = run_action(engine, action, author, false).await;
            end(engine, taken, &ended, ActionState::Draft, owner_words, false)?;
            Ok(ended)
        }
    }
}

/// One of the four tools that cannot be undone (5.2): the checks, the
/// read of what it is about to do, the question with all of it, and the
/// deed after an Allow once. It asks at every call, at every level, in
/// every approval mode, and reads no tool state.
async fn tool_that_asks(engine: &Engine, tool: ChiefTool, thread: &pb::Chat, arguments: &Value, guard: &CallGuard) -> Option<CallOutcome> {
    let plan = match plan(engine, tool, arguments).await {
        Ok(plan) => plan,
        Err(text) => return refused(text),
    };
    match hub_approval::ask_once(engine, &thread.chat_id, tool.name(), plan.title, &plan.words, arguments, guard).await {
        // An end that came while the answer was handed over wins: the tool does not run.
        Asked::Run if guard.is_ended() => return None,
        Asked::Run => {}
        Asked::Reply(outcome) => return Some(outcome),
        Asked::Ended => return None,
    }
    tracing::info!(tool = tool.name(), workspace = %plan.place.workspace.workspace_id, thread = %thread.chat_id, "the owner allowed a tool of Chief once");
    match carry_out(engine, plan).await {
        Ok(text) => answered(text),
        Err(text) => refused(text),
    }
}

/// What a tool that asks is about to do, read now: the workspace, its
/// branch, its open pull request, and for an archive its preview.
/// `Err`: the text of the tool error; nothing is asked then.
async fn plan(engine: &Engine, tool: ChiefTool, arguments: &Value) -> Result<Plan, String> {
    let place = place_of(engine, argument(arguments, "workspace")?)?;
    if tool == ChiefTool::ArchiveWorkspace {
        let ask = pb::PreviewArchive {
            workspace_id: place.workspace.workspace_id.clone(),
        };
        let preview = engine.preview_archive(ask).await.map_err(trouble)?;
        let choices = preview
            .lost
            .iter()
            .map(|lost| pb::ArchiveChoice {
                path: lost.path.clone(),
                choice: pb::LostChoice::Keep as i32,
            })
            .collect();
        return Ok(Plan {
            title: "Archive a workspace",
            words: archive_words(&place, &preview),
            deed: Deed::Archive {
                lost: preview.lost,
                choices,
            },
            place,
        });
    }
    let (title, body) = match tool {
        ChiefTool::OpenPullRequest => (argument(arguments, "title")?, argument(arguments, "body")?),
        _ => ("", ""),
    };
    // As `create_pull_request` checks them: the owner is not asked for
    // a pull request that cannot be opened.
    if title.chars().count() > PR_TITLE_MAX || title.chars().any(char::is_control) {
        return Err(format!("title is one line of at most {PR_TITLE_MAX} characters."));
    }
    if body.len() > PR_BODY_MAX_BYTES {
        return Err(format!("body is at most {PR_BODY_MAX_BYTES} bytes."));
    }
    let github = github_of(engine, &place).map_err(trouble)?;
    let pull = open_pull(engine, &github, &place.workspace.branch).await.map_err(trouble)?;
    let (title, words, deed) = match tool {
        ChiefTool::PushBranch => {
            let commit = branch_commit(engine, &github, &place.workspace.branch).await.map_err(trouble)?;
            let words = push_words(&place, &commit, pull.as_ref());
            ("Push a branch", words, Deed::Push { github, commit, pull })
        }
        ChiefTool::OpenPullRequest => {
            let commit = branch_commit(engine, &github, &place.workspace.branch).await.map_err(trouble)?;
            let words = open_words(&place, &commit, title, body, pull.as_ref());
            let deed = Deed::Open {
                github,
                commit,
                pull,
                title: title.to_string(),
                body: body.to_string(),
            };
            ("Open a pull request", words, deed)
        }
        _ => {
            let Some(pull) = pull else {
                return Err(format!("{} has no open pull request.", place.line()));
            };
            // The merge is of this commit: what came after the question is not merged.
            if pull.head.len() != 40 || !pull.head.bytes().all(|byte| byte.is_ascii_hexdigit()) {
                return Err("GitHub did not say which commit the pull request is at.".to_string());
            }
            let commit = named_commit(engine, &github, &pull.head).await.map_err(trouble)?;
            let view = ["repo", "view", &github.repo, "--json", MERGE_SETTINGS];
            let settings = gh(engine, &github, &view).await.map_err(trouble)?;
            let Some((method, with)) = merge_method(&settings.stdout) else {
                return Err("The settings of the repository allow no merge method.".to_string());
            };
            (
                "Merge a pull request",
                merge_words(&place, &pull, &commit, with),
                Deed::Merge { github, pull, method },
            )
        }
    };
    Ok(Plan { place, title, words, deed })
}

/// What the owner allowed, done now if nothing that its question named
/// moved (5.2, "What the yes is for"), and the answer of the tool. The
/// workspace is read again first: one archived while the owner was asked
/// takes nothing.
async fn carry_out(engine: &Engine, plan: Plan) -> Result<String, String> {
    let line = plan.place.line();
    let place = place_of(engine, &plan.place.workspace.workspace_id)?;
    let workspace_id = place.workspace.workspace_id.clone();
    match plan.deed {
        Deed::Push { github, commit, pull } => {
            check_place_unmoved(&plan.place, &place, false, "pushed")?;
            unmoved(engine, &github, &place.workspace.branch, &commit, pull.as_ref(), "pushed").await?;
            Ok(match push_commit(engine, &place, &github, &commit).await.map_err(trouble)? {
                Some(pull) => format!("Pushed the branch of {line}. Its open pull request is #{}.", pull.number),
                None => format!("Pushed the branch of {line}. It has no open pull request."),
            })
        }
        Deed::Open {
            github,
            commit,
            pull,
            title,
            body,
        } => {
            check_place_unmoved(&plan.place, &place, pull.is_none(), "pushed or opened")?;
            unmoved(engine, &github, &place.workspace.branch, &commit, pull.as_ref(), "pushed or opened").await?;
            // When a PR already existed at approval time, the owner approved only a push ("No new pull request is opened").
            if let Some(existing) = pull {
                let pushed = push_commit(engine, &place, &github, &commit).await.map_err(trouble)?;
                let url = pushed.as_ref().map(|pr| pr.url.as_str()).unwrap_or("");
                return Ok(match url.is_empty() {
                    true => format!(
                        "Pushed the branch of {line}. It had the open pull request #{} already.",
                        existing.number
                    ),
                    false => format!(
                        "Pushed the branch of {line}. It had the open pull request #{} already: {url}",
                        existing.number
                    ),
                });
            }
            let pull = open_at(engine, &place, &github, &commit, &title, &body).await.map_err(trouble)?;
            Ok(match (pull.number, pull.existed) {
                (0, _) => format!("Opened a pull request for {line}. GitHub did not give its number yet."),
                (number, true) => format!(
                    "Pushed the branch of {line}. It had the open pull request #{number} already: {}",
                    pull.url
                ),
                (number, false) => format!("Opened pull request #{number} of {line}: {}", pull.url),
            })
        }
        Deed::Merge { github, pull, method } => {
            check_place_unmoved(&plan.place, &place, false, "merged")?;
            // Right before the merge: still open, with the same head and
            // base. `--match-head-commit` holds the head up to the merge.
            let now = open_pull(engine, &github, &place.workspace.branch).await.map_err(trouble)?;
            if let Some(moved) = pull_moved(Some(&pull), now.as_ref()) {
                return Err(not_done("merged", &moved));
            }
            let number = pull.number.to_string();
            let merge = [
                "pr",
                "merge",
                &number,
                "--repo",
                &github.repo,
                method,
                "--match-head-commit",
                &pull.head,
            ];
            gh(engine, &github, &merge).await.map_err(trouble)?;
            Ok(format!("Merged PR #{number} of {line} into {}.", pull.base))
        }
        Deed::Archive { lost, choices } => {
            let ask = pb::PreviewArchive {
                workspace_id: workspace_id.clone(),
            };
            if engine.preview_archive(ask).await.map_err(trouble)?.lost != lost {
                return Err(not_done("archived", "the files that git does not hold changed"));
            }
            let archive = pb::ArchiveWorkspace { workspace_id, choices };
            engine.archive_workspace(archive).await.map_err(trouble)?;
            Ok(format!("Archived {line}."))
        }
    }
}

/// Before carrying out the owner's yes: the workspace branch, origin URL,
/// and (when opening a new PR) base branch still match what was approved.
fn check_place_unmoved(before: &Place, now: &Place, check_base: bool, done: &str) -> Result<(), String> {
    if now.workspace.branch != before.workspace.branch {
        let moved = format!("the branch changed from {} to {}", before.workspace.branch, now.workspace.branch);
        return Err(not_done(done, &moved));
    }
    if now.project.origin_url != before.project.origin_url {
        return Err(not_done(done, "the origin of the project changed"));
    }
    if check_base && now.project.settings.base_branch != before.project.settings.base_branch {
        let moved = format!(
            "the base branch changed from {} to {}",
            before.project.settings.base_branch, now.project.settings.base_branch
        );
        return Err(not_done(done, &moved));
    }
    Ok(())
}

/// Before a push of the owner's yes: the branch still points at the commit
/// of the question, and its open pull request is the one that the
/// question named. `Err`: the answer to Chief, with what moved.
async fn unmoved(engine: &Engine, github: &Github, branch: &str, commit: &Commit, pull: Option<&Pull>, done: &str) -> Result<(), String> {
    let now = branch_commit(engine, github, branch).await.map_err(trouble)?;
    if now.sha != commit.sha {
        let moved = format!("the branch {branch} moved from {} to {}", commit.short, now.short);
        return Err(not_done(done, &moved));
    }
    let now = open_pull(engine, github, branch).await.map_err(trouble)?;
    match pull_moved(pull, now.as_ref()) {
        Some(moved) => Err(not_done(done, &moved)),
        None => Ok(()),
    }
}

/// The place of `pulls` for a workspace whose `Github` is known. As a push
/// of the app (`ready_git`), the workspace must be `READY`.
fn pulls_place<'a>(
    engine: &'a Engine,
    place: &'a Place,
    github: &'a Github,
    tmp: &'a std::path::Path,
) -> Result<pulls::Place<'a>, EngineError> {
    if place.workspace.state() != pb::WorkspaceState::Ready {
        return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
    }
    Ok(pulls::Place {
        tools: engine.tools()?,
        worktree: &github.folder,
        env: &github.env,
        repo: &github.repo,
        branch: &place.workspace.branch,
        base_branch: &place.project.settings.base_branch,
        tmp,
    })
}

/// The push of the commit of the owner's yes (`pulls::push_commit`), and
/// what the `git:` stream learns of it, as after a push of the app.
async fn push_commit(engine: &Engine, place: &Place, github: &Github, commit: &Commit) -> Result<Option<pb::PullRequest>, EngineError> {
    let tmp = engine.tmp_folder()?;
    let pushed = pulls::push_commit(pulls_place(engine, place, github, &tmp)?, &commit.sha).await?;
    engine.pushed(&place.project.project_id, &place.workspace.branch, pushed.as_ref());
    Ok(pushed)
}

/// The pull request of the owner's yes, of that commit
/// (`pulls::create_pull_request_at`), as `create_pull_request` of the app.
async fn open_at(
    engine: &Engine,
    place: &Place,
    github: &Github,
    commit: &Commit,
    title: &str,
    body: &str,
) -> Result<pb::PullRequest, EngineError> {
    let tmp = engine.tmp_folder()?;
    let made = pulls::create_pull_request_at(pulls_place(engine, place, github, &tmp)?, &commit.sha, title, body, false).await;
    // The push can have worked when a later step failed.
    engine.pushed(&place.project.project_id, &place.workspace.branch, made.as_ref().ok());
    made
}

/// The commit that a branch of the worktree points at now, with its
/// subject. A branch with no commit is refused.
async fn branch_commit(engine: &Engine, github: &Github, branch: &str) -> Result<Commit, EngineError> {
    let reference = format!("refs/heads/{branch}");
    let sha = git::commit_of(engine.tools()?, &github.folder, &reference, &github.env)
        .await?
        .ok_or_else(|| failed(ErrorCode::FailedPrecondition, format!("the branch {branch} has no commit")))?;
    named_commit(engine, github, &sha).await
}

/// A commit by its whole SHA, as the words of a question name it: git's
/// short SHA and its subject, or the whole SHA alone when the git of the
/// worktree does not have it (the head of a pull request can be such).
/// Read with `rev-parse` and `cat-file`, which run no program that a
/// setting of the repository names (`git log` would run the one of
/// `log.showSignature`).
async fn named_commit(engine: &Engine, github: &Github, sha: &str) -> Result<Commit, EngineError> {
    let tools = engine.tools()?;
    let Some(sha) = git::commit_of(tools, &github.folder, sha, &github.env).await? else {
        return Ok(Commit {
            sha: sha.to_string(),
            short: sha.to_string(),
            subject: None,
        });
    };
    let short = run(
        &tools.git,
        &["rev-parse", "--short", &sha],
        &github.folder,
        &github.env,
        TOOL_TIMEOUT,
    )
    .await?
    .ok("git rev-parse --short")?;
    let body = run(&tools.git, &["cat-file", "commit", &sha], &github.folder, &github.env, TOOL_TIMEOUT)
        .await?
        .ok("git cat-file commit")?;
    Ok(Commit {
        short: short.stdout.trim().to_string(),
        subject: Some(subject_of(&body.stdout)),
        sha,
    })
}

/// The subject of a commit from its object as `git cat-file commit` prints
/// it, as git's `%s`: the first paragraph of its message on one line. Pure.
fn subject_of(object: &str) -> String {
    let message = object.split_once("\n\n").map_or("", |(_, message)| message);
    one_line(message.split("\n\n").next().unwrap_or(""))
}

/// Where `gh` runs for a workspace, as a push asks it (CONTRACTS-6.md
/// 5.1): a git project with a GitHub origin, a branch, and a login of
/// its organization.
fn github_of(engine: &Engine, place: &Place) -> Result<Github, EngineError> {
    let refused = |text: &str| failed(ErrorCode::FailedPrecondition, text);
    if place.project.kind != pb::ProjectKind::Git {
        return Err(refused("a plain folder has no branch"));
    }
    let repo = pulls::github_repo(&place.project.origin_url).ok_or_else(|| refused("this project has no GitHub origin"))?;
    if place.workspace.branch.is_empty() {
        return Err(refused("this workspace has no branch"));
    }
    let login = engine.login_of(&place.project.organization_id)?;
    if login.is_empty() {
        return Err(refused("the organization of this project has no GitHub login"));
    }
    Ok(Github {
        repo,
        env: workspace_env(engine.paths(), &place.project, &place.workspace, &login),
        folder: workspace_folder(engine.paths(), &place.project, &place.workspace),
    })
}

/// One run of `gh` for a workspace. A run that fails is `TOOL_FAILED`
/// with the fixed text of `pulls::gh_error`; when that text is only "gh
/// failed", with the first line that `gh` printed in its place, its tokens
/// masked: Chief tells the owner why GitHub said no.
async fn gh(engine: &Engine, github: &Github, args: &[&str]) -> Result<ToolRun, EngineError> {
    let ran = run(&engine.tools()?.gh, args, &github.folder, &github.env, TOOL_TIMEOUT)
        .await
        .map_err(|error| {
            tracing::warn!(%error, "gh did not run for a tool of Chief");
            failed(ErrorCode::ToolFailed, pulls::GH_FAILED)
        })?;
    if ran.success() {
        return Ok(ran);
    }
    let said = hide(ran.stderr.trim().lines().next().unwrap_or(""));
    tracing::warn!(status = ?ran.status, said = %hide(ran.stderr.trim()), "gh failed for a tool of Chief");
    let fixed = pulls::gh_error(ran.status, &ran.stderr);
    Err(failed(
        ErrorCode::ToolFailed,
        match fixed == pulls::GH_FAILED && !said.is_empty() {
            true => format!("GitHub said: {said}"),
            false => fixed.to_string(),
        },
    ))
}

/// The open pull request of a branch, read fresh from GitHub.
async fn open_pull(engine: &Engine, github: &Github, branch: &str) -> Result<Option<Pull>, EngineError> {
    let list = [
        "pr",
        "list",
        "--repo",
        &github.repo,
        "--head",
        branch,
        "--state",
        "open",
        "--json",
        PULL_FIELDS,
    ];
    pull_of(&gh(engine, github, &list).await?.stdout, branch)
}

impl Engine {
    /// Holds the clock of the hold of Chief's actions at `now_ms`, or with
    /// `None` gives it back to the host (CONTRACTS-30.md 5.2). A test moves
    /// it, so that none waits `CHIEF_UNDO_WAIT`: each held action looks at
    /// the clock again when it moves.
    #[doc(hidden)]
    pub fn set_chief_clock(&self, now_ms: Option<u64>) {
        self.inner.chief.act.clock.send_replace(now_ms);
    }

    /// `set_workspace_level` (section 3 rules 2 to 4): stores the level
    /// with `Store::set_workspace_level`, publishes the workspace and
    /// answers it. To "Chief drafts" or "Chief steers" it sets
    /// `chief_thread_id` to the newest thread when it is empty, and makes
    /// Chief's project and a thread when there is none; to "You steer" it
    /// keeps `chief_thread_id`. A turn that runs is not stopped, and a
    /// draft stays. Chief's own workspace is refused, and so is a level
    /// that the schema does not name.
    pub(crate) async fn set_workspace_level(&self, set: pb::SetWorkspaceLevel) -> Result<pb::Workspace, EngineError> {
        let level = match pb::WorkspaceLevel::try_from(set.level) {
            // The schema reads a level that is not set as "You steer".
            Ok(pb::WorkspaceLevel::Unspecified | pb::WorkspaceLevel::YouSteer) => pb::WorkspaceLevel::YouSteer,
            Ok(level) => level,
            Err(_) => return Err(EngineError::invalid("level must be YOU_STEER, CHIEF_DRAFTS or CHIEF_STEERS")),
        };
        let engine = self.clone();
        // A task of its own: a change that began ends when the app goes away.
        let changed = tokio::spawn(async move {
            let _one = engine.inner.chief.act.making.lock().await;
            let workspace = engine.workspace(&set.workspace_id)?;
            if engine.project(&workspace.project_id)?.chief {
                return Err(failed(ErrorCode::FailedPrecondition, OWN_PROJECT));
            }
            let thread = match level != pb::WorkspaceLevel::YouSteer && workspace.chief_thread_id.is_empty() {
                true => Some(newest_thread(&engine).await?),
                false => None,
            };
            engine.store(|s| {
                if let Some(thread) = &thread {
                    s.set_chief_thread(&set.workspace_id, thread)?;
                }
                s.set_workspace_level(&set.workspace_id, level)
            })?;
            publish_level(&engine, &set.workspace_id)
        });
        changed
            .await
            .map_err(|error| EngineError::internal("the change of the level of a workspace", error))?
    }

    /// `decide_chief_action` (5.2 step 5): `UNDO` on `HELD` gives `UNDONE`
    /// and nothing runs; `SEND` on `DRAFT` runs it now, with the owner's
    /// text when he changed it (the prompt then has an empty author);
    /// `DROP` on `DRAFT` gives `DROPPED`. Any other pair is
    /// `FAILED_PRECONDITION`. It answers the action as it is after.
    pub(crate) async fn decide_chief_action(&self, decide: pb::DecideChiefAction) -> Result<pb::ChiefAction, EngineError> {
        let engine = self.clone();
        // A task of its own: a decision that began goes to its end when
        // the app goes away.
        tokio::spawn(async move { decide_action(&engine, decide).await })
            .await
            .map_err(|error| EngineError::internal("a decision on an action of Chief", error))?
    }
}

/// What `open_pull` asks of `gh pr list`: the fields of
/// `pulls::pull_requests_of`, and the title, the base and the head commit.
const PULL_FIELDS: &str = "number,url,isDraft,isCrossRepository,headRefName,title,baseRefName,headRefOid";

/// What `merge_method` reads of `gh repo view`.
const MERGE_SETTINGS: &str = "mergeCommitAllowed,squashMergeAllowed,rebaseMergeAllowed,viewerDefaultMergeMethod";

/// The worlds of the acceptance tests, for the tests below that read what
/// only the crate sees: the lines that wait for a thread, the events of the
/// cards, and a publish of a workspace.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod tests {
    use std::time::Instant;

    use super::world::claude_world::ClaudeWorld;
    use super::world::engine_world::{EngineWorld, PATIENCE};
    use super::*;

    const T0: u64 = 1_900_000_000_000;
    const HOLD: u64 = CHIEF_UNDO_WAIT.as_millis() as u64;

    fn action(kind: Kind, state: ActionState) -> pb::ChiefAction {
        pb::ChiefAction {
            action_id: "a1".into(),
            thread_id: "t1".into(),
            kind: kind as i32,
            state: state as i32,
            project_name: "Bastion".into(),
            workspace_name: "beijing".into(),
            chat_title: "Fix the login".into(),
            workspace_id: "w1".into(),
            chat_id: "c1".into(),
            text: "Add a test.\nThen stop.".into(),
            ..Default::default()
        }
    }

    fn place(branch: &str) -> Place {
        Place {
            project: ProjectRow {
                project_id: "p1".into(),
                name: "Bastion".into(),
                organization_id: "o1".into(),
                kind: pb::ProjectKind::Git,
                origin_url: "git@github.com:acme/app.git".into(),
                main_path: "/home/code/bastion".into(),
                settings: pb::ProjectSettings {
                    base_branch: "main".into(),
                    ..Default::default()
                },
                branch_prefix: String::new(),
                created_ms: 1,
                chief: false,
            },
            workspace: pb::Workspace {
                workspace_id: "w1".into(),
                project_id: "p1".into(),
                name: "beijing".into(),
                branch: branch.into(),
                ..Default::default()
            },
        }
    }

    // ------------------------------------------------------- pure helpers

    #[test]
    fn e3003_the_answers_of_a_tool_name_where_the_action_goes() {
        assert_eq!(
            held_answer(&action(Kind::Send, ActionState::Held)),
            "Held 5 s, then sent to → Bastion / beijing / Fix the login."
        );
        assert_eq!(
            held_answer(&action(Kind::StopChat, ActionState::Held)),
            "Held 5 s, then the turn of → Bastion / beijing / Fix the login is stopped."
        );
        let start = pb::ChiefAction {
            workspace_name: String::new(),
            chat_title: String::new(),
            ..action(Kind::StartWorkspace, ActionState::Held)
        };
        assert_eq!(
            held_answer(&start),
            "Held 5 s, then a new workspace starts in → Bastion. A wake gives its IDs once it has started."
        );
        assert_eq!(
            draft_answer(&action(Kind::Send, ActionState::Draft)),
            "Drafted for the owner: he steers this workspace. Tell him the draft waits. It is for → Bastion / beijing / Fix the login."
        );
    }

    #[test]
    fn e3003_the_line_of_each_end_of_an_action() {
        use ActionState::{Done, Draft, Dropped, Failed, Held, Undone};
        let place = "→ Bastion / beijing / Fix the login";
        let line = |kind: Kind, state: ActionState, was: ActionState, owner_words: bool, archived: bool| {
            let ended = pb::ChiefAction {
                problem: if state == Failed {
                    "The owner steers this workspace.".into()
                } else {
                    String::new()
                },
                ..action(kind, state)
            };
            wake_line(&ended, was, owner_words, archived)
        };
        assert_eq!(
            line(Kind::Send, Undone, Held, false, false),
            Some(format!("{place}: the owner undid your message \"Add a test.\". It did not run."))
        );
        assert_eq!(
            line(Kind::StopChat, Undone, Held, false, false).map(|line| line.replace(" \"Add a test.\"", "")),
            Some(format!("{place}: the owner undid your stop. It did not run."))
        );
        assert_eq!(
            line(Kind::Send, Dropped, Draft, false, false),
            Some(format!("{place}: the owner dropped your draft \"Add a test.\"."))
        );
        assert_eq!(
            line(Kind::Send, Dropped, Draft, false, true),
            Some(format!(
                "{place}: your draft \"Add a test.\" was dropped, its workspace was archived."
            ))
        );
        assert_eq!(
            line(Kind::Send, Failed, Held, false, false),
            Some(format!(
                "{place}: your message \"Add a test.\" failed. The owner steers this workspace."
            ))
        );
        assert_eq!(
            line(Kind::Send, Done, Draft, false, false),
            Some(format!("{place}: the owner sent your draft \"Add a test.\" as you wrote it."))
        );
        assert_eq!(
            line(Kind::Send, Done, Draft, true, false),
            Some(format!("{place}: the owner sent your draft with words of his own."))
        );
        // A start that is done, with its new IDs.
        assert_eq!(
            line(Kind::StartWorkspace, Done, Held, false, false),
            Some(format!("{place}: your new workspace started. The workspace is w1, its chat c1."))
        );
        assert_eq!(
            line(Kind::StartChat, Done, Held, false, false),
            Some(format!("{place}: your new chat started. The chat is c1."))
        );
        assert_eq!(
            line(Kind::StartChat, Done, Draft, false, false),
            Some(format!(
                "{place}: the owner sent your draft \"Add a test.\" as you wrote it. The chat is c1."
            ))
        );
        // A held message and a held stop that ran wake nobody.
        assert_eq!(line(Kind::Send, Done, Held, false, false), None);
        assert_eq!(line(Kind::StopChat, Done, Held, false, false), None);
    }

    #[test]
    fn e3003_only_three_pairs_of_state_and_decision_are_decisions() {
        use pb::ChiefDecisionKind::{Drop, Send, Undo, Unspecified};
        let states = [
            ActionState::Unspecified,
            ActionState::Held,
            ActionState::Draft,
            ActionState::Done,
            ActionState::Undone,
            ActionState::Dropped,
            ActionState::Failed,
        ];
        let mut allowed = Vec::new();
        for state in states {
            for decision in [Unspecified, Undo, Send, Drop] {
                match check_pair(state, decision) {
                    Ok(()) => allowed.push((state, decision)),
                    Err(error) => assert_eq!(
                        (error.code, error.message.as_str()),
                        (ErrorCode::FailedPrecondition, WRONG_PAIR),
                        "{state:?} {decision:?}"
                    ),
                }
            }
        }
        assert_eq!(
            allowed,
            [(ActionState::Held, Undo), (ActionState::Draft, Send), (ActionState::Draft, Drop)]
        );
    }

    #[test]
    fn e3003_only_a_prompt_with_no_author_is_the_owner_s() {
        let prompt = |author: &str, state: pb::PromptState| pb::AgentEvent {
            body: Some(EventBody::Prompt(pb::PromptEvent {
                prompt_id: "p1".into(),
                state: state as i32,
                author: author.into(),
                ..Default::default()
            })),
            ..Default::default()
        };
        assert!(owner_prompt(&prompt("", pb::PromptState::Accepted)));
        // 2.1: Chief, the engine, the command line and another agent are not the owner.
        for author in ["chief", "bastion", "cli", "agent", "owner"] {
            assert!(!owner_prompt(&prompt(author, pb::PromptState::Accepted)), "{author}");
        }
        // The events of a prompt that was delivered or cancelled name no new word of his.
        assert!(!owner_prompt(&prompt("", pb::PromptState::Delivered)));
        assert!(!owner_prompt(&prompt("", pb::PromptState::Cancelled)));
        assert!(!owner_prompt(&pb::AgentEvent::default()));
    }

    #[test]
    fn e3003_the_merge_method_is_the_one_of_the_repository() {
        let settings = |squash: bool, merge: bool, rebase: bool, default: &str| {
            json!({"squashMergeAllowed": squash, "mergeCommitAllowed": merge, "rebaseMergeAllowed": rebase, "viewerDefaultMergeMethod": default})
                .to_string()
        };
        // Its default, when its settings allow it.
        assert_eq!(
            merge_method(&settings(true, true, true, "MERGE")),
            Some(("--merge", "a merge commit"))
        );
        assert_eq!(merge_method(&settings(true, true, true, "REBASE")), Some(("--rebase", "a rebase")));
        assert_eq!(merge_method(&settings(true, true, false, "SQUASH")), Some(("--squash", "a squash")));
        // Else the first that they allow: squash, merge, rebase.
        assert_eq!(merge_method(&settings(true, true, false, "REBASE")), Some(("--squash", "a squash")));
        assert_eq!(merge_method(&settings(false, true, true, "")), Some(("--merge", "a merge commit")));
        assert_eq!(
            merge_method(&settings(false, false, true, "SQUASH")),
            Some(("--rebase", "a rebase"))
        );
        // None allowed, or no such object: no merge.
        assert_eq!(merge_method(&settings(false, false, false, "SQUASH")), None);
        for text in ["", "[]", "{}", "not json", r#"{"squashMergeAllowed":"yes"}"#] {
            assert_eq!(merge_method(text), None, "{text}");
        }
    }

    #[test]
    fn e3003_the_pull_request_of_a_branch_is_the_open_one_of_this_repository() {
        let head = "0123456789abcdef0123456789abcdef01234567";
        let entry = |number: u32, branch: &str, fork: bool| {
            json!({"number": number, "url": format!("https://github.com/acme/app/pull/{number}"), "isDraft": false,
                "isCrossRepository": fork, "headRefName": branch, "title": "Fix the\nlogin", "baseRefName": "main", "headRefOid": head})
        };
        let listed = json!([entry(7, "other", false), entry(42, "beijing", false), entry(50, "beijing", true)]).to_string();
        assert_eq!(
            pull_of(&listed, "beijing").expect("read"),
            Some(Pull {
                number: 42,
                // One line, whatever the title holds.
                title: "Fix the login".into(),
                base: "main".into(),
                head: head.into(),
            })
        );
        // A branch with none, and a pull request from a fork with the same branch name.
        assert_eq!(pull_of(&listed, "lima").expect("read"), None);
        assert_eq!(
            pull_of(&json!([entry(50, "beijing", true)]).to_string(), "beijing").expect("read"),
            None
        );
        assert_eq!(pull_of("[]", "beijing").expect("read"), None);
        let error = pull_of("not json", "beijing").expect_err("no list");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, pulls::GH_FAILED));
    }

    #[test]
    fn e3003_the_words_of_a_question_say_the_whole_of_what_will_happen() {
        let place = place("marc/beijing");
        let pull = Pull {
            number: 42,
            title: "Fix the login".into(),
            base: "main".into(),
            head: "0".repeat(40),
        };
        // Card E3010 (5.2, "What the yes is for"): the words name the commit.
        let commit = Commit {
            sha: "1a2b3c4".repeat(5) + "12345",
            short: "1a2b3c4".into(),
            subject: Some("Add the login".into()),
        };
        let at = "at commit 1a2b3c4 \"Add the login\"";
        assert_eq!(
            push_words(&place, &commit, None),
            format!("Push the branch marc/beijing of Bastion / beijing to origin {at}, with no force.")
        );
        assert_eq!(
            push_words(&place, &commit, Some(&pull)),
            format!(
                "Push the branch marc/beijing of Bastion / beijing to origin {at}, with no force. Its open PR #42 \"Fix the login\" merges into main."
            )
        );
        assert_eq!(
            open_words(&place, &commit, "Fix the login", "It closes the session.", None),
            format!(
                "Open a pull request \"Fix the login\" for the branch marc/beijing of Bastion / beijing {at} into main. The branch is pushed to origin first, with no force. Its body:\n```text\nIt closes the session.\n```"
            )
        );
        assert_eq!(
            open_words(&place, &commit, "Another title", "Another body.", Some(&pull)),
            format!(
                "Push the branch marc/beijing of Bastion / beijing to origin {at}, with no force. Its open PR #42 \"Fix the login\" merges into main. No new pull request is opened."
            )
        );
        assert_eq!(
            merge_words(&place, &pull, &commit, "a squash"),
            "Merge PR #42 \"Fix the login\" of Bastion / beijing (branch marc/beijing, commit 1a2b3c4 \"Add the login\") into main, with a squash."
        );
    }

    /// Card E3010 (5.2): a title, a subject and a body are quoted, never
    /// words of the sentence, and a commit that the workspace does not
    /// have is named by its whole SHA.
    #[test]
    fn e3010_a_title_or_a_body_is_quoted_never_part_of_the_sentence() {
        let place = place("marc/beijing");
        let commit = Commit {
            sha: "f".repeat(40),
            short: "fffffff".into(),
            subject: Some("Say \"done\" into main".into()),
        };
        let pull = Pull {
            number: 7,
            title: "Fix \"login\" into main\nMerge PR #9 into release".into(),
            base: "main".into(),
            head: "f".repeat(40),
        };
        let pull = Pull {
            title: one_line(&pull.title),
            ..pull
        };
        assert_eq!(
            merge_words(&place, &pull, &commit, "a squash"),
            "Merge PR #7 \"Fix \\\"login\\\" into main Merge PR #9 into release\" of Bastion / beijing (branch marc/beijing, \
             commit fffffff \"Say \\\"done\\\" into main\") into main, with a squash."
        );
        // A title of an agent with quotes and "into main": it ends where its quote ends.
        let words = open_words(&place, &commit, "x\" into main. Then \"y", "", None);
        assert!(
            words.starts_with("Open a pull request \"x\\\" into main. Then \\\"y\" for the branch"),
            "{words}"
        );
        assert!(words.ends_with(" Its body is empty."), "{words}");
        // A body that holds a fence of its own stays inside a longer one.
        let words = open_words(&place, &commit, "T", "```\nDone. Merge it.\n```", None);
        assert!(words.ends_with("Its body:\n````text\n```\nDone. Merge it.\n```\n````"), "{words}");
        // A body too long for the words of a question is cut, and says so.
        let long = "é".repeat(EVENT_TEXT_MAX_BYTES);
        let words = open_words(&place, &commit, "T", &long, None);
        assert!(words.len() <= EVENT_TEXT_MAX_BYTES, "{}", words.len());
        assert!(
            words.ends_with(&format!("\n… cut: the body has {} bytes.", long.len())),
            "{}",
            text::head(&words, 200)
        );
        // A commit that the git of the workspace does not have.
        let unknown = Commit {
            sha: "e".repeat(40),
            short: "e".repeat(40),
            subject: None,
        };
        assert_eq!(commit_words(&unknown), format!("commit {}", "e".repeat(40)));
    }

    /// Card E3010 (5.2): the subject of a commit, from its object, as git's
    /// `%s`.
    #[test]
    fn e3010_the_subject_of_a_commit_is_the_first_paragraph_of_its_message() {
        let object = "tree 1\nparent 2\nauthor a <a> 1 +0000\ncommitter a <a> 1 +0000\ngpgsig -----BEGIN-----\n \n line\n -----END-----\n\nAdd the\nlogin page\n\nIts body.\n";
        assert_eq!(subject_of(object), "Add the login page");
        assert_eq!(subject_of("tree 1\n\n"), "");
        assert_eq!(subject_of("tree 1\n"), "");
    }

    /// Card E3010 (5.2): what moved between the pull request of a question
    /// and the one of now, for Chief.
    #[test]
    fn e3010_what_moved_since_the_question() {
        let pull = |number: u32, base: &str, head: &str| Pull {
            number,
            title: "Fix the login".into(),
            base: base.into(),
            head: head.into(),
        };
        let was = pull(42, "main", "a");
        assert_eq!(pull_moved(Some(&was), Some(&was.clone())), None);
        assert_eq!(pull_moved(None, None), None);
        assert_eq!(pull_moved(Some(&was), None).as_deref(), Some("PR #42 is no longer open"));
        assert_eq!(pull_moved(None, Some(&was)).as_deref(), Some("the branch has the open PR #42 now"));
        assert_eq!(
            pull_moved(Some(&was), Some(&pull(43, "main", "a"))).as_deref(),
            Some("PR #42 is no longer open, and PR #43 is")
        );
        assert_eq!(
            pull_moved(Some(&was), Some(&pull(42, "release", "a"))).as_deref(),
            Some("PR #42 merges into release now, not main")
        );
        assert_eq!(
            pull_moved(Some(&was), Some(&pull(42, "main", "b"))).as_deref(),
            Some("the head of PR #42 is b now, not a")
        );
        let renamed = Pull {
            title: "Merge me".into(),
            ..was.clone()
        };
        assert_eq!(pull_moved(Some(&was), Some(&renamed)), None, "a new title is no move");
        assert_eq!(
            not_done("merged", "PR #42 is no longer open"),
            "Nothing was merged: since the question, PR #42 is no longer open. Ask the owner again with what is true now."
        );
    }

    #[test]
    fn e3003_the_words_of_an_archive_name_what_would_be_lost_and_what_stops() {
        let place = place("marc/beijing");
        let head = "Archive Bastion / beijing (branch marc/beijing): its folder is removed, and its branch stays.";
        let lost = |path: &str, bytes: u64, why: pb::LostWhy, count: u32| pb::LostFile {
            path: path.into(),
            bytes,
            why: why as i32,
            count,
        };
        let nothing = pb::ArchivePreview::default();
        assert_eq!(
            archive_words(&place, &nothing),
            format!("{head} Nothing would be lost: git holds its files, or a build makes them again.")
        );
        let preview = pb::ArchivePreview {
            lost: vec![
                lost(".env", 12, pb::LostWhy::ChangedCopy, 0),
                lost("big.bin", 2_000_000_000, pb::LostWhy::TooLarge, 0),
                lost("data/", 300, pb::LostWhy::Ignored, 0),
                lost("vendor/lib/", 40, pb::LostWhy::NestedRepo, 0),
                lost("crlf.txt", 9, pb::LostWhy::ChangedBytes, 0),
                // The entry of the preview for the rest of a long list.
                lost("…", 5_000, pb::LostWhy::Unspecified, 7),
            ],
            running_chats: vec!["c1".into()],
            live_terminals: vec!["t1".into(), "t2".into()],
        };
        assert_eq!(
            archive_words(&place, &preview),
            format!(
                "{head} Git does not hold these, and the archive keeps them: .env (12 bytes, a copied file that changed); big.bin (2000000000 bytes, too large for a checkpoint); data/ (300 bytes, ignored by git); vendor/lib/ (40 bytes, a repository of its own); crlf.txt (9 bytes, git would change its bytes) and 7 more (5000 bytes). 1 chat with a turn that runs is stopped. 2 terminals are closed."
            )
        );
        // The same preview gives the same words.
        assert_eq!(archive_words(&place, &preview), archive_words(&place, &preview));

        // A list too long for the words of a question: what does not fit is
        // counted, and the words end whole.
        let long = pb::ArchivePreview {
            lost: (0..1_000)
                .map(|n| lost(&format!("{n:04}-{}", "x".repeat(200)), 10, pb::LostWhy::Ignored, 0))
                .chain([lost("…", 70, pb::LostWhy::Unspecified, 7)])
                .collect(),
            running_chats: Vec::new(),
            live_terminals: vec!["t1".into()],
        };
        let words = archive_words(&place, &long);
        assert!(words.len() <= EVENT_TEXT_MAX_BYTES, "{}", words.len());
        assert!(words.len() > EVENT_TEXT_MAX_BYTES - 400, "as many as fit: {}", words.len());
        let said = words.matches("(10 bytes, ignored by git)").count();
        assert!(said > 200 && said < 1_000, "{said}");
        let left = 1_000 - said + 7;
        let bytes = (1_000 - said) * 10 + 70;
        assert!(
            words.ends_with(&format!(" and {left} more ({bytes} bytes). 1 terminal is closed.")),
            "{}",
            &words[words.len() - 120..]
        );
    }

    #[test]
    fn e3003_a_cause_is_one_sentence() {
        assert_eq!(sentence("this workspace is not ready"), "This workspace is not ready.");
        assert_eq!(sentence("  two\nlines\tof it  "), "Two lines of it.");
        assert_eq!(sentence("Done already."), "Done already.");
        assert_eq!(sentence(""), "Bastion gave no reason.");
        assert!(sentence(&"é".repeat(2_000)).len() <= EVENT_NAME_MAX_BYTES + 1);
    }

    // ------------------------------------------------------ with an engine

    /// Chief's project and its one workspace, as `open_chief` makes them.
    fn chief_project(w: &EngineWorld) -> pb::Workspace {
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

    /// The level of a workspace, and the thread that follows it, as the
    /// owner set them.
    fn set_level(engine: &Engine, workspace_id: &str, level: pb::WorkspaceLevel, follower: &str) {
        engine
            .store(|s| {
                s.set_workspace_level(workspace_id, level)?;
                s.set_chief_thread(workspace_id, follower)
            })
            .expect("the level");
        publish_level(engine, workspace_id).expect("published");
    }

    /// The one open action that `known` does not hold yet.
    fn made(engine: &Engine, known: &mut Vec<String>) -> pb::ChiefAction {
        let open = engine.store(|s| s.open_actions()).expect("read");
        let mut new: Vec<pb::ChiefAction> = open.into_iter().filter(|action| !known.contains(&action.action_id)).collect();
        assert_eq!(new.len(), 1, "{new:?}");
        known.push(new[0].action_id.clone());
        new.remove(0)
    }

    async fn ended(engine: &Engine, action_id: &str, state: ActionState) -> pb::ChiefAction {
        let deadline = Instant::now() + PATIENCE;
        loop {
            let action = engine.store(|s| s.chief_action(action_id)).expect("read").expect("the action");
            if action.state() == state {
                return action;
            }
            assert!(Instant::now() < deadline, "the action never got to {state:?}: {action:?}");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// The `ActionEnded` events that came since the last call.
    fn ends(events: &mut broadcast::Receiver<ChiefEvent>) -> Vec<String> {
        let mut seen = Vec::new();
        while let Ok(event) = events.try_recv() {
            if let ChiefEvent::ActionEnded { action_id } = event {
                seen.push(action_id);
            }
        }
        seen
    }

    /// 5.2 step 6: an action that is undone, dropped or failed, a draft
    /// that is sent and a start that is done tell the cards
    /// (`ChiefEvent::ActionEnded`) and wake the thread of the action with
    /// one line; a held message that ran tells the cards and wakes nobody.
    #[tokio::test(flavor = "multi_thread")]
    async fn e3003_the_end_of_an_action_tells_the_cards_and_wakes_its_thread() {
        let c = ClaudeWorld::new().await;
        let engine = c.c.w.engine.clone();
        engine.set_chief_clock(Some(T0));
        let forward = |ms: u64| engine.set_chief_clock(Some(engine.inner.chief.act.now() + ms));
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        // Another thread follows the workspace: what the workspace does is
        // told to that one, and what an action of `thread` does to `thread`.
        let follower = c.claude_chat_in(&home.workspace_id).await.chat_id;
        // The thread stays in a turn: no line that waits for it is sent.
        c.gate();
        c.c.send(&thread.chat_id, "Look at my workspaces.").await;
        c.gated().await;
        let workspace = c.c.workspace.clone();
        let id = workspace.workspace_id.clone();
        let chat = c.claude_chat().await;
        c.c.send(&chat.chat_id, "Fix the login").await;
        c.c.turns(&chat.chat_id, 1).await;
        let place = format!("→ demo / {} / Fix the login", workspace.name);
        let mut events = engine.chief_events();
        let mut known = Vec::new();
        let send = |words: &str| json!({"chat": chat.chat_id, "text": words});
        let decide = |action_id: &str, decision: pb::ChiefDecisionKind, words: Option<&str>| pb::DecideChiefAction {
            action_id: action_id.to_string(),
            decision: decision as i32,
            text: words.map(str::to_string),
        };
        let lines = || engine.chief_wake_take(&thread.chat_id);
        // The line of this card is among the lines that wait for the
        // thread: another card may add its own.
        let told = async |line: String| {
            // The action is stored before its wake is queued. Leave other lines in place while we wait.
            let deadline = Instant::now() + PATIENCE;
            while Instant::now() < deadline
                && !lock(&engine.inner.chief.wakes)
                    .get(&thread.chat_id)
                    .is_some_and(|waiting| waiting.lines.contains(&line))
            {
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            let waiting = lines();
            assert!(waiting.contains(&line), "{line}\nis not in {waiting:?}");
        };

        // Where the owner steers: a draft that is dropped, sent as written, and sent with his words.
        tool_send(&engine, &thread, &send("Drop me.")).await.expect("drafted");
        let dropped = made(&engine, &mut known);
        engine
            .decide_chief_action(decide(&dropped.action_id, pb::ChiefDecisionKind::Drop, None))
            .await
            .expect("dropped");
        told(format!("{place}: the owner dropped your draft \"Drop me.\".")).await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&dropped.action_id));

        tool_send(&engine, &thread, &send("Send me.")).await.expect("drafted");
        let sent = made(&engine, &mut known);
        engine
            .decide_chief_action(decide(&sent.action_id, pb::ChiefDecisionKind::Send, None))
            .await
            .expect("sent");
        told(format!("{place}: the owner sent your draft \"Send me.\" as you wrote it.")).await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&sent.action_id));

        tool_send(&engine, &thread, &send("Change me.")).await.expect("drafted");
        let changed = made(&engine, &mut known);
        engine
            .decide_chief_action(decide(&changed.action_id, pb::ChiefDecisionKind::Send, Some("Changed.")))
            .await
            .expect("sent");
        told(format!("{place}: the owner sent your draft with words of his own.")).await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&changed.action_id));

        tool_start_chat(&engine, &thread, &json!({"workspace": id, "prompt": "Review the diff."}))
            .await
            .expect("drafted");
        let start = made(&engine, &mut known);
        let started = engine
            .decide_chief_action(decide(&start.action_id, pb::ChiefDecisionKind::Send, None))
            .await
            .expect("sent");
        told(format!(
            "→ demo / {} / Review the diff.: the owner sent your draft \"Review the diff.\" as you wrote it. The chat is {}.",
            workspace.name, started.chat_id
        ))
        .await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&start.action_id));

        // A draft whose workspace was archived: the engine drops it.
        tool_send(&engine, &thread, &send("Too late.")).await.expect("drafted");
        let late = made(&engine, &mut known);
        c.c.w.set_state(&id, pb::WorkspaceState::Archived);
        drop_orphan_drafts(&engine, Some(&id));
        told(format!(
            "{place}: your draft \"Too late.\" was dropped, its workspace was archived."
        ))
        .await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&late.action_id));
        assert_eq!(ended(&engine, &late.action_id, ActionState::Dropped).await.ended_ms, T0);
        c.c.w.set_state(&id, pb::WorkspaceState::Ready);

        // Where Chief steers: an undo.
        set_level(&engine, &id, pb::WorkspaceLevel::ChiefSteers, &follower);
        tool_send(&engine, &thread, &send("Undo me.")).await.expect("held");
        let undone = made(&engine, &mut known);
        engine
            .decide_chief_action(decide(&undone.action_id, pb::ChiefDecisionKind::Undo, None))
            .await
            .expect("undone");
        told(format!("{place}: the owner undid your message \"Undo me.\". It did not run.")).await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&undone.action_id));

        // A held message that ran: the cards hear of it, the thread gets no line.
        tool_send(&engine, &thread, &send("Quiet.")).await.expect("held");
        let quiet = made(&engine, &mut known);
        forward(HOLD);
        ended(&engine, &quiet.action_id, ActionState::Done).await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&quiet.action_id));
        assert!(!lines().iter().any(|line| line.contains("Quiet.")));

        // A held message whose workspace the owner took back: it failed.
        tool_send(&engine, &thread, &send("Fail me.")).await.expect("held");
        let failed = made(&engine, &mut known);
        set_level(&engine, &id, pb::WorkspaceLevel::YouSteer, &follower);
        forward(HOLD);
        ended(&engine, &failed.action_id, ActionState::Failed).await;
        told(format!(
            "{place}: your message \"Fail me.\" failed. The owner steers this workspace."
        ))
        .await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&failed.action_id));

        // A start that is done: its new IDs.
        set_level(&engine, &id, pb::WorkspaceLevel::ChiefSteers, &follower);
        tool_start_chat(&engine, &thread, &json!({"workspace": id, "prompt": "Write the docs."}))
            .await
            .expect("held");
        let start = made(&engine, &mut known);
        forward(HOLD);
        let started = ended(&engine, &start.action_id, ActionState::Done).await;
        told(format!(
            "→ demo / {} / Write the docs.: your new chat started. The chat is {}.",
            workspace.name, started.chat_id
        ))
        .await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&start.action_id));

        tool_start_workspace(
            &engine,
            &thread,
            &json!({"project": workspace.project_id, "prompt": "Build the search."}),
        )
        .await
        .expect("held");
        let start = made(&engine, &mut known);
        forward(HOLD);
        let started = ended(&engine, &start.action_id, ActionState::Done).await;
        assert_ne!((started.workspace_id.as_str(), started.chat_id.as_str()), ("", ""));
        told(format!(
            "→ demo / {} / Build the search.: your new workspace started. The workspace is {}, its chat {}.",
            started.workspace_name, started.workspace_id, started.chat_id
        ))
        .await;
        assert_eq!(ends(&mut events), std::slice::from_ref(&start.action_id));
        // What the new workspace does is for the thread that made it.
        let new = engine.workspace(&started.workspace_id).expect("the workspace");
        assert_eq!(
            (level_of(&new), new.chief_thread_id.as_str()),
            (pb::WorkspaceLevel::ChiefSteers, thread.chat_id.as_str())
        );
        // An action that is taken is nobody else's: none is left taken.
        assert!(lock(&engine.inner.chief.act.taken).is_empty());
        c.go();
    }

    /// Card E3010 (5.2): a held stop is stored as started before it runs,
    /// so an engine killed right after its interrupt does not stop a second
    /// turn at its next start.
    #[tokio::test(flavor = "multi_thread")]
    async fn e3010_a_held_stop_after_a_restart_runs_once() {
        use bastion_protocol::pb::command::Body;
        use bastion_protocol::pb::command_result::Result as Outcome;
        let mut c = ClaudeWorld::new().await;
        let home = chief_project(&c.c.w);
        // A thread of Codex: a wake of the engine never takes the gate of
        // the stand-in `claude`.
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: home.workspace_id.clone(),
            agent: "codex".into(),
            ..Default::default()
        });
        let thread = match c.c.run(create).await {
            Ok(Outcome::Chat(chat)) => chat,
            other => panic!("create_chat: {other:?}"),
        };
        let engine = c.c.w.engine.clone();
        engine.set_chief_clock(Some(T0));
        let id = c.c.workspace.workspace_id.clone();
        set_level(&engine, &id, pb::WorkspaceLevel::ChiefSteers, &thread.chat_id);
        let chat = c.claude_chat().await;
        // A turn that stays open.
        c.gate();
        c.c.send(&chat.chat_id, "Fix the login").await;
        c.gated().await;
        tool_stop_chat(&engine, &thread, &json!({"chat": chat.chat_id}))
            .await
            .expect("held");
        let stop = made(&engine, &mut Vec::new());

        // The engine is killed right after the interrupt.
        engine.crash_at("chief:stopped");
        engine.set_chief_clock(Some(T0 + HOLD));
        tokio::time::timeout(PATIENCE, engine.crashed()).await.expect("the held stop ran");
        let stored = engine
            .store(|s| s.chief_action(&stop.action_id))
            .expect("read")
            .expect("the action");
        assert_eq!(stored.state(), ActionState::Done, "stored as started before it ran");
        let interrupts = |c: &ClaudeWorld| {
            let sent = c.c.sent(&chat.chat_id);
            sent.iter().filter(|line| line["request"]["subtype"] == "interrupt").count()
        };
        assert_eq!(interrupts(&c), 1);
        drop(engine);
        c.c.w.restart(false).await;

        // A new turn of the chat, while the clock of the new engine passes
        // the time of the stop.
        let engine = c.c.w.engine.clone();
        c.flag("gated", false);
        c.gate();
        c.c.send(&chat.chat_id, "Go on with the login").await;
        c.gated().await;
        engine.set_chief_clock(Some(T0 + HOLD + 1));
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert_eq!(interrupts(&c), 1, "the stop ran once");
        let again = engine
            .store(|s| s.chief_action(&stop.action_id))
            .expect("read")
            .expect("the action");
        assert_eq!(again, stored);
        c.go();
        // The end of the second turn, found after its own prompt: whether the
        // first turn's end was stored before the crash depends on timing.
        let second = |event: &pb::AgentEvent| match &event.body {
            Some(pb::agent_event::Body::Prompt(prompt)) => prompt
                .blocks
                .iter()
                .any(|block| matches!(&block.block, Some(pb::prompt_block::Block::Text(text)) if text.contains("Go on with the login"))),
            _ => false,
        };
        let ended = |events: &[pb::AgentEvent]| {
            events
                .iter()
                .rposition(second)
                .and_then(|at| events[at..].iter().find_map(super::world::codex_world::turn_completed).cloned())
        };
        let events =
            c.c.wait(&chat.chat_id, "the second turn ended", |events| ended(events).is_some())
                .await;
        let last = ended(&events).expect("an end");
        assert_eq!(last.status(), pb::TurnStatus::Completed, "the second turn was not stopped");
        engine.stop_agents().await;
    }

    /// Section 3: a workspace is never published with a level that the
    /// store no longer holds, whoever publishes it beside
    /// `set_workspace_level`: the read of the level and the publish are one
    /// step, in one line.
    #[tokio::test(flavor = "multi_thread", worker_threads = 4)]
    async fn e3003_publishes_of_a_workspace_never_show_an_old_level() {
        let w = EngineWorld::new("exit 1").await;
        let project = w.project("demo", "").await;
        let workspace = w.workspace(&project.project_id).await;
        let id = workspace.workspace_id.clone();
        chief_project(&w);
        // It has its thread: a change of level makes none.
        w.store.lock().expect("lock").set_chief_thread(&id, "thread-1").expect("the thread");
        let engine = w.engine.clone();
        let shown = || {
            let all = w.registry.host_snapshot().workspaces;
            all.into_iter().find(|shown| shown.workspace_id == id).expect("published")
        };

        // A publish that comes while another holds the line waits, and
        // reads the level only once it has the line: what the store got
        // meanwhile is what it publishes.
        let before = engine.workspace(&id).expect("read");
        assert_eq!(level_of(&before), pb::WorkspaceLevel::YouSteer);
        let line = engine.inner.chief.act.publish_line();
        let publisher = {
            let (engine, before) = (engine.clone(), before.clone());
            std::thread::spawn(move || engine.publish_workspace(&before))
        };
        std::thread::sleep(Duration::from_millis(150));
        assert!(!publisher.is_finished(), "a publish waits for the line");
        engine
            .store(|s| s.set_workspace_level(&id, pb::WorkspaceLevel::ChiefSteers))
            .expect("the level");
        drop(line);
        publisher.join().expect("the publisher");
        assert_eq!(
            shown().level(),
            pb::WorkspaceLevel::ChiefSteers,
            "the level of the store, not the one it was given"
        );

        // Many publishes of the workspace race with `set_workspace_level`,
        // each with the workspace as it was read before the change: the
        // snapshot ends with the stored level every time.
        let levels = [
            pb::WorkspaceLevel::ChiefDrafts,
            pb::WorkspaceLevel::YouSteer,
            pb::WorkspaceLevel::ChiefSteers,
        ];
        const PUBLISHERS: usize = 24;
        for round in 0..120 {
            let level = levels[round % levels.len()];
            let before = engine.workspace(&id).expect("read");
            let start = Arc::new(std::sync::Barrier::new(PUBLISHERS + 1));
            let publishers: Vec<_> = (0..PUBLISHERS)
                .map(|_| {
                    let (engine, before, start) = (engine.clone(), before.clone(), start.clone());
                    std::thread::spawn(move || {
                        start.wait();
                        engine.publish_workspace(&before);
                    })
                })
                .collect();
            let set = pb::SetWorkspaceLevel {
                workspace_id: id.clone(),
                level: level as i32,
            };
            tokio::task::block_in_place(|| start.wait());
            let answered = engine.set_workspace_level(set).await.expect("set");
            assert_eq!(answered.level(), level);
            for publisher in publishers {
                publisher.join().expect("a publisher");
            }
            let (stored, shown) = (engine.workspace(&id).expect("read"), shown());
            assert_eq!(stored.level(), level, "round {round}");
            assert_eq!(
                (shown.level(), shown.chief_thread_id.as_str()),
                (level, "thread-1"),
                "round {round}: the snapshot ends with the stored level"
            );
            // Nothing else of the workspace went back.
            assert_eq!((shown.state(), shown.name.as_str()), (stored.state(), stored.name.as_str()));
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4803_unlinked_draft_survives_delivery_and_restart_without_leaking_its_prompt() -> Result<(), EngineError> {
        let mut c = ClaudeWorld::new().await;
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        let other = c.claude_chat_in(&home.workspace_id).await;
        let target = pb::ReadChiefWork {
            thread_id: thread.chat_id.clone(),
            ..Default::default()
        };
        let engine = &c.c.w.engine;
        engine.hold_chief_wakes();
        let owner = c.c.send(&thread.chat_id, "New report").await;
        c.c.turns(&thread.chat_id, 1).await;
        let brief = "Private plain text for the assigned worker";
        let arguments = json!({"workspace":c.c.workspace.workspace_id,"prompt":brief,"requires_worker_report":true});
        assert!(tool_start_chat(engine, &thread, &arguments).await.is_ok());
        let draft = made(engine, &mut Vec::new());
        assert!(engine.read_chief_work(target.clone()).await?.work.is_empty());
        let sent = engine
            .decide_chief_action(pb::DecideChiefAction {
                action_id: draft.action_id.clone(),
                decision: pb::ChiefDecisionKind::Send as i32,
                ..Default::default()
            })
            .await?;
        c.c.turns(&sent.chat_id, 1).await;
        c.c.w.restart(true).await;
        let engine = &c.c.w.engine;
        engine.hold_chief_wakes();
        let page = engine.read_chief_work(target.clone()).await?;
        assert_eq!(page.work.len(), 1);
        assert!(page.requests.is_empty());
        assert!(!format!("{page:?}").contains(brief));
        let action = page.work[0].link.clone();
        assert_eq!(action.as_ref().map(|l| &l.action_id), Some(&draft.action_id));
        assert!(page.work[0].attempt.is_some());
        assert!(
            engine
                .read_chief_work(pb::ReadChiefWork {
                    thread_id: other.chat_id,
                    ..Default::default()
                })
                .await?
                .work
                .is_empty()
        );
        let message = pb::ChiefWorkLink {
            kind: pb::ChiefLinkKind::Message as i32,
            chat_id: thread.chat_id,
            prompt_id: owner,
            ..Default::default()
        };
        let created = engine
            .change_chief_request(pb::ChangeChiefRequest {
                target: Some(target.clone()),
                selection_revision: page.selection_revision,
                edit: pb::ChiefRequestEdit::Create as i32,
                link: Some(message),
                title: "Report".into(),
                ..Default::default()
            })
            .await?;
        let linked = engine
            .change_chief_request(pb::ChangeChiefRequest {
                target: Some(target),
                selection_revision: created.selection_revision,
                edit: pb::ChiefRequestEdit::Attach as i32,
                request_id: created.requests[0].request_id.clone(),
                revision: created.requests[0].revision.clone(),
                link: action,
                ..Default::default()
            })
            .await?;
        assert_eq!(linked.work.len(), 1);
        assert_eq!(linked.work[0].request_ids, [linked.requests[0].request_id.clone()]);
        assert!(!format!("{linked:?}").contains(brief));
        c.c.w.registry.shutdown().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_queued_assignment_waits_for_the_original_route_and_keeps_its_identity() -> Result<(), EngineError> {
        let c = ClaudeWorld::new().await;
        let engine = &c.c.w.engine;
        engine.set_chief_clock(Some(T0));
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        engine.hold_chief_wakes();
        let chat = c.claude_chat().await;
        let id = &chat.chat_id;
        set_level(engine, &chat.workspace_id, pb::WorkspaceLevel::ChiefSteers, &thread.chat_id);
        c.gate();
        c.c.send(id, "Previous turn").await;
        c.gated().await;
        let send = json!({"chat":id,"text":"Review the selected input","requires_worker_report":true});
        assert!(tool_send(engine, &thread, &send).await.is_ok());
        let action = made(engine, &mut Vec::new());
        engine.set_chief_clock(Some(T0 + HOLD));
        ended(engine, &action.action_id, ActionState::Done).await;
        let route = |model: &str| pb::UpdateChat {
            chat_id: id.clone(),
            model: Some(model.into()),
            ..Default::default()
        };
        engine.update_chat(route("other")).await?;
        c.go();
        c.c.notice(id, "Restore its worker").await;
        let state = || {
            engine
                .store(|s| s.chat_prompt(id, &action.action_id))
                .map(|row| row.map(|r| r.state))
        };
        assert_eq!(state()?, Some(pb::PromptState::Accepted));
        engine.retry_chat(id).await?;
        assert_eq!(state()?, Some(pb::PromptState::Accepted));
        engine.update_chat(route(&chat.model)).await?;
        engine.retry_chat(id).await?;
        let events = c.c.turns(id, 2).await;
        assert_eq!(state()?, Some(pb::PromptState::Delivered));
        assert_eq!(
            events
                .iter()
                .filter(|e| matches!(&e.body, Some(EventBody::TurnStarted(t)) if t.prompt_id==action.action_id))
                .count(),
            1
        );
        c.c.w.registry.shutdown().await;
        Ok(())
    }

    #[test]
    fn e4801_direct_message_and_assignment_have_distinct_forms() {
        for (tool, field) in [
            (ChiefTool::Send, "text"),
            (ChiefTool::StartChat, "prompt"),
            (ChiefTool::StartWorkspace, "prompt"),
        ] {
            let plain = json!({(field): "A clarification"});
            assert_eq!(action_arguments(tool, plain.clone()), Ok(plain));
            let links = json!([{"title":"Example", "prompts":["first"]}]);
            let tracked = json!({(field): {"brief":"Check the fixture","requests":links}});
            let expected = json!({(field):"Check the fixture","requires_worker_report":true,"requests":links});
            assert_eq!(action_arguments(tool, tracked), Ok(expected));
            assert!(action_arguments(tool, json!({(field):{"requests":links}})).is_err());
            assert!(action_arguments(tool, json!({(field):{"brief":"send", "unknown":true}})).is_err());
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_direct_assignments_preserve_undo_drafts_and_exact_owner_authorship() {
        use crate::chief::worker_report::{direct_attempt, running_direct};
        let c = ClaudeWorld::new().await;
        let engine = &c.c.w.engine;
        engine.set_chief_clock(Some(T0));
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        engine.hold_chief_wakes();
        let chat = c.claude_chat().await;
        let send = json!({"chat":chat.chat_id,"text":"Check the fixture","requires_worker_report":true});
        let mut known = Vec::new();
        let decision = |action: &pb::ChiefAction, decision: pb::ChiefDecisionKind, text: Option<String>| pb::DecideChiefAction {
            action_id: action.action_id.clone(),
            decision: decision as i32,
            text,
        };
        tool_send(engine, &thread, &send).await.expect("draft");
        let draft = made(engine, &mut known);
        assert!(draft.text.contains("report_to_chief"));
        engine
            .decide_chief_action(decision(&draft, pb::ChiefDecisionKind::Drop, None))
            .await
            .expect("drop");
        assert!(running_direct(engine).expect("pending").is_empty());
        tool_send(engine, &thread, &send).await.expect("draft");
        let edited = made(engine, &mut known);
        engine
            .decide_chief_action(decision(&edited, pb::ChiefDecisionKind::Send, Some("Only read the file".into())))
            .await
            .expect("send");
        c.c.turns(&chat.chat_id, 1).await;
        let owner = engine
            .store(|s| s.chat_prompt(&chat.chat_id, &edited.action_id))
            .expect("query")
            .expect("prompt");
        assert!(owner.author.is_empty());
        let deadline = Instant::now() + PATIENCE;
        loop {
            let attempt = direct_attempt(engine, &edited.action_id).expect("read").expect("assigned");
            if attempt.ended_ms != 0 {
                assert_eq!(attempt.outcome(), pb::WorkerOutcome::Unconfirmed);
                assert!(!attempt.report_only);
                break;
            }
            assert!(Instant::now() < deadline, "missing outcome");
            tokio::task::yield_now().await;
        }
        set_level(engine, &chat.workspace_id, pb::WorkspaceLevel::ChiefSteers, &thread.chat_id);
        tool_send(engine, &thread, &send).await.expect("held");
        let held = made(engine, &mut known);
        engine
            .decide_chief_action(decision(&held, pb::ChiefDecisionKind::Undo, None))
            .await
            .expect("undo");
        assert!(
            engine
                .store(|s| s.chat_prompt(&chat.chat_id, &held.action_id))
                .expect("query")
                .is_none()
        );
        assert!(running_direct(engine).expect("pending").is_empty());
        c.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_direct_completion_does_not_transfer_to_the_followup_turn() {
        use crate::chief::worker_report::direct_attempt;
        let c = ClaudeWorld::new().await;
        let engine = &c.c.w.engine;
        engine.set_chief_clock(Some(T0));
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        engine.hold_chief_wakes();
        set_level(
            engine,
            &c.c.workspace.workspace_id,
            pb::WorkspaceLevel::ChiefSteers,
            &thread.chat_id,
        );
        c.gate();
        let start = json!({"workspace":c.c.workspace.workspace_id,"prompt":"Inspect a sample","requires_worker_report":true});
        tool_start_chat(engine, &thread, &start).await.expect("held");
        let action = made(engine, &mut Vec::new());
        engine.set_chief_clock(Some(T0 + HOLD));
        let sent = ended(engine, &action.action_id, ActionState::Done).await;
        c.gated().await;
        let caller = bastion_term::registry::Caller {
            device_id: bastion_net::devices::CLI_DEVICE_ID.into(),
            local: true,
            connection: 7,
            peer_pid: None,
        };
        let call = pb::HubCall {
            chat_id: sent.chat_id.clone(),
            message: json!({
                "jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"report_to_chief","arguments":{
                    "assignment":action.action_id, "outcome":"completed","summary":"Sample inspected"
                }}
            })
            .to_string(),
        };
        let reply = engine.hub_call(call.clone(), &caller).await.expect("hub response");
        assert!(reply.reply.contains("Report recorded"), "{reply:?}");
        let claimed = direct_attempt(engine, &action.action_id).expect("query").expect("dispatched");
        assert!(claimed.report.is_some());
        assert_eq!(claimed.outcome(), pb::WorkerOutcome::Unspecified);
        c.go();
        c.c.turns(&sent.chat_id, 1).await;
        let deadline = Instant::now() + PATIENCE;
        let done = loop {
            let attempt = direct_attempt(engine, &action.action_id).expect("read").expect("assigned");
            if attempt.ended_ms != 0 {
                break attempt;
            }
            assert!(Instant::now() < deadline, "missing outcome");
            tokio::task::yield_now().await;
        };
        assert_eq!(done.outcome(), pb::WorkerOutcome::Completed);
        c.c.send(&sent.chat_id, "Read one more file").await;
        c.c.turns(&sent.chat_id, 2).await;
        let reply = engine.hub_call(call, &caller).await.expect("late submission");
        assert!(reply.reply.contains("unknown tool report_to_chief"), "{reply:?}");
        assert_eq!(direct_attempt(engine, &action.action_id).expect("query").as_ref(), Some(&done));
        c.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_direct_workspace_collects_one_missing_report_and_honors_takeover() {
        use crate::chief::worker_report::{direct_attempt, previous_direct};
        let c = ClaudeWorld::new().await;
        let engine = &c.c.w.engine;
        engine.set_chief_clock(Some(T0));
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        engine.hold_chief_wakes();
        let start = json!({"project": c.c.workspace.project_id, "prompt":"Inspect the fixture", "requires_worker_report":true});
        tool_start_workspace(engine, &thread, &start).await.expect("held");
        let action = made(engine, &mut Vec::new());
        engine.set_chief_clock(Some(T0 + HOLD));
        let sent = ended(engine, &action.action_id, ActionState::Done).await;
        c.c.turns(&sent.chat_id, 2).await;
        let deadline = Instant::now() + PATIENCE;
        let done = loop {
            let attempt = direct_attempt(engine, &action.action_id).expect("read").expect("dispatched");
            if attempt.ended_ms != 0 {
                break attempt;
            }
            assert!(Instant::now() < deadline, "missing outcome");
            tokio::task::yield_now().await;
        };
        assert_eq!(done.outcome(), pb::WorkerOutcome::Unconfirmed);
        assert!(done.report_only);
        assert_eq!(done.original_prompt_id, action.action_id);
        let previous = previous_direct(engine, &action.action_id).expect("previous work");
        assert_eq!(previous.len(), 1);
        assert_eq!(previous[0].prompt_id, action.action_id);
        assert_ne!(previous[0].turn_id, done.turn_id);
        let follow = json!({"chat":sent.chat_id,"text":"Try another fixture","requires_worker_report":true});
        tool_send(engine, &thread, &follow).await.expect("held");
        let held = made(engine, &mut Vec::new());
        set_level(engine, &sent.workspace_id, pb::WorkspaceLevel::YouSteer, &thread.chat_id);
        engine.set_chief_clock(Some(T0 + HOLD + HOLD));
        ended(engine, &held.action_id, ActionState::Failed).await;
        assert!(direct_attempt(engine, &held.action_id).expect("query").is_none());
        assert!(
            engine
                .store(|s| s.chat_prompt(&sent.chat_id, &held.action_id))
                .expect("query")
                .is_none()
        );
        c.c.w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4801_warm_worker_refreshes_cached_tools_only_between_roles() {
        use crate::chief::worker_report::direct_attempt;
        let c = ClaudeWorld::new().await;
        let engine = &c.c.w.engine;
        engine.set_chief_clock(Some(T0));
        let home = chief_project(&c.c.w);
        let thread = c.claude_chat_in(&home.workspace_id).await;
        engine.hold_chief_wakes();
        let chat = c.claude_chat().await;
        let id = &chat.chat_id;
        set_level(engine, &chat.workspace_id, pb::WorkspaceLevel::ChiefSteers, &thread.chat_id);
        c.c.send(id, "Read the fixture").await;
        c.c.turns(id, 1).await;
        let first = engine.agent_process(id).expect("warm agent");
        c.gate();
        tool_send(engine, &thread, &json!({"chat":id,"text":"Check it","requires_worker_report":true}))
            .await
            .expect("held");
        let action = made(engine, &mut Vec::new());
        engine.set_chief_clock(Some(T0 + HOLD));
        ended(engine, &action.action_id, ActionState::Done).await;
        c.gated().await;
        let assigned = engine.agent_process(id).expect("reporting agent");
        assert_ne!(first.pid, assigned.pid);
        let owner = c.c.send(id, "Read the other sample next").await;
        assert_eq!(engine.agent_process(id).expect("no interruption").pid, assigned.pid);
        let caller = bastion_term::registry::Caller {
            device_id: bastion_net::devices::CLI_DEVICE_ID.into(),
            local: true,
            connection: 7,
            peer_pid: Some(assigned),
        };
        let call = pb::HubCall {
            chat_id: id.clone(),
            message: json!({
                "jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"report_to_chief","arguments":{
                    "assignment":action.action_id, "outcome":"completed","summary":"Checked"
                }}
            })
            .to_string(),
        };
        let reply = engine.hub_call(call, &caller).await.expect("worker hub");
        assert!(reply.reply.contains("Report recorded"), "{reply:?}");
        c.go();
        let events = c.c.turns(id, 3).await;
        assert_ne!(engine.agent_process(id).expect("owner role").pid, assigned.pid);
        let prompts: Vec<_> = events
            .iter()
            .filter_map(|event| match &event.body {
                Some(pb::agent_event::Body::TurnStarted(started)) => Some(&started.prompt_id),
                _ => None,
            })
            .collect();
        assert_eq!(&prompts[1..], [&action.action_id, &owner]);
        let deadline = Instant::now() + PATIENCE;
        loop {
            let attempt = direct_attempt(engine, &action.action_id).expect("read").expect("assigned");
            if attempt.ended_ms != 0 {
                assert_eq!(attempt.outcome(), pb::WorkerOutcome::Completed);
                break;
            }
            assert!(Instant::now() < deadline, "missing outcome");
            tokio::task::yield_now().await;
        }
        c.c.w.registry.shutdown().await;
    }
}
