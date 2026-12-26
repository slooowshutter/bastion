//! Card S3001 (lead). Chief, the owner's main agent (CONTRACTS-30.md): what
//! the engine cards of part 30 share, so that each of them writes a file of
//! its own.
//!
//! This file is real code: Chief's tools on the hub and their dispatch, the
//! publishing of an action, an item, a plan and Chief's home, the events
//! that the cards listen to (`ChiefEvent`), the lines that wait for a thread
//! (`chief_wake`), and the small helpers that every card needs. The other
//! files are the cards': `home.rs` (E3001), `read.rs` (E3002), `act.rs`
//! (E3003), `wake.rs` (E3004), `plan.rs` (E3005), `run.rs` (E3006). The
//! prompt of an author other than the owner is `Engine::send_prompt_as`, in
//! `chats.rs` beside `send_prompt`. The tables are `bastion_store::chief`.
//!
//! A change to one action, one item or one plan is the work of one card,
//! which makes its changes one after the other: `publish_*` stores and
//! publishes what it is given, and does not order two callers.

pub(crate) mod act;
mod answers;
mod evidence;
mod history;
pub(crate) mod home;
pub(crate) mod plan;
pub(crate) mod read;
mod recovery;
pub(crate) mod routing;
pub(crate) mod run;
pub(crate) mod run_step;
pub(crate) mod wake;
pub(crate) mod worker_report;

#[cfg(test)]
mod tests;

use std::collections::{HashMap, VecDeque};
use std::sync::Mutex;

use bastion_agent::decode::AgentKind;
use bastion_agent::hub::CallOutcome;
use bastion_agent::tools::{ChiefTool, Family, HubTool, HubToolKind};
use bastion_core::EngineError;
use bastion_core::limits::{CHIEF_READ_MAX_BYTES, CHIEF_WAKE_LINES_MAX, EVENT_NAME_MAX_BYTES, SESSION_SUBSCRIBER_QUEUE};
use bastion_core::text;
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::chief::ChiefNoticeId;
use serde_json::Value;
use tokio::sync::broadcast;

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, upsert};
use crate::helpers::lock;

/// `PromptEvent.author` of a prompt that Chief wrote: with the tool `send`,
/// or as the first prompt of a chat that it started (CONTRACTS-30.md 2.1).
pub(crate) const AUTHOR_CHIEF: &str = "chief";

/// `PromptEvent.author` of a prompt that the engine wrote: a wake, or a
/// prompt of a plan.
pub(crate) const AUTHOR_BASTION: &str = "bastion";

/// `PromptEvent.author` of a message that the voice agent passes to Chief
/// with `ask_chief` (2.1, section 9). Never the owner's word.
pub(crate) const AUTHOR_VOICE: &str = "voice";

/// 5.2: the first line of the text that an agent gets from Chief. An empty
/// line follows it, then the text.
pub(crate) const FROM_CHIEF: &str = "From Chief, the owner's main agent, for the owner:";

/// 5.2: the first line of a prompt with the author `bastion`.
pub(crate) const FROM_BASTION: &str = "From Bastion, not from the owner:";

/// 5.2: the first line of a prompt with the author `cli`. Where a prompt
/// came from is said by this line of the engine, never guessed from its
/// text (2.1).
pub(crate) const FROM_CLI: &str = "From the bastion command line, not from the app:";
/// 2.1: the first line of a prompt with the author `voice`. The owner's own
/// lines of the talk follow it, then the voice agent's message.
pub(crate) const FROM_VOICE: &str = "From the owner, by voice. His own words, as the ears heard them:";

/// The last line of an answer that was cut (section 5).
const CUT_LINE: &str = "\n… cut";

/// Something happened on the host that a card of part 30 may act on
/// (`Engine::chief_event`, `Engine::chief_events`). The engine sends the
/// first five where they happen; the cards send the last three.
///
/// An event names what changed and holds none of it: a receiver reads the
/// state of now. A receiver that falls `SESSION_SUBSCRIBER_QUEUE` events
/// behind gets `RecvError::Lagged`, and reads the whole state again.
// The cards send the last three; until they are merged only the tests do.
#[allow(dead_code)]
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum ChiefEvent {
    /// A turn of a chat ended and no prompt of the chat waits. `failed`:
    /// why, when it did not complete ("it was interrupted", the error of
    /// the agent, the end of its process). Not sent for a turn that ended
    /// at a usage limit: the engine starts it again on another account, or
    /// the chat waits at the limit and its state says so. Not sent when the
    /// engine stops.
    TurnEnded {
        chat_id: String,
        workspace_id: String,
        failed: Option<String>,
    },
    /// An agent asks the user a question, or asks to leave its plan mode
    /// (`ToolKind::Question`, `ToolKind::PlanExit`). Never a permission to
    /// run a tool or a command.
    QuestionAsked {
        chat_id: String,
        workspace_id: String,
        request_id: String,
    },
    /// A prompt of the owner (an empty author) was accepted.
    OwnerPrompt { chat_id: String, workspace_id: String },
    /// A `WorkspaceProgress` was published.
    Progress { workspace_id: String },
    /// A `Workspace` was published.
    WorkspaceChanged { workspace_id: String },
    /// An action left its open set: `DONE`, `UNDONE`, `DROPPED` or `FAILED`
    /// (card E3003 sends it).
    ActionEnded { action_id: String },
    /// The owner answered an item (card E3004 sends it).
    ItemAnswered { item_id: String },
    /// A plan was stored with a change (cards E3005 and E3006 send it).
    PlanChanged { plan_id: String },
}

/// The lines that wait for one thread (section 6).
#[derive(Default)]
struct Waiting {
    /// Oldest first, at most `CHIEF_WAKE_LINES_MAX`.
    lines: VecDeque<String>,
    /// Aligned with lines. A durable entry can only be sent under its original prompt ID.
    sources: VecDeque<Option<ChiefNoticeId>>,
    /// How many older lines were dropped to keep that limit.
    dropped: usize,
}

/// What part 30 keeps in memory (`Inner::chief`): the channel of the
/// events, the lines that wait for each thread, and what each card keeps.
pub(crate) struct Chief {
    events: broadcast::Sender<ChiefEvent>,
    /// By the chat ID of the thread.
    wakes: Mutex<HashMap<String, Waiting>>,
    recovery: recovery::State,
    // Each card reads its own; until it is merged nothing does.
    #[allow(dead_code)]
    pub(crate) home: home::State,
    #[allow(dead_code)]
    pub(crate) act: act::State,
    #[allow(dead_code)]
    pub(crate) wake: wake::State,
    #[allow(dead_code)]
    pub(crate) plan: plan::State,
    #[allow(dead_code)]
    pub(crate) run: run::State,
}

impl Default for Chief {
    fn default() -> Chief {
        Chief {
            events: broadcast::channel(SESSION_SUBSCRIBER_QUEUE).0,
            wakes: Mutex::new(HashMap::new()),
            recovery: Default::default(),
            home: Default::default(),
            act: Default::default(),
            wake: Default::default(),
            plan: Default::default(),
            run: Default::default(),
        }
    }
}

/// The part of the `host` snapshot that part 30 owns (2.3), from the store.
pub(crate) struct ChiefSnapshot {
    pub(crate) home: Option<pb::ChiefHome>,
    pub(crate) actions: Vec<pb::ChiefAction>,
    pub(crate) items: Vec<pb::ChiefItem>,
    pub(crate) plans: Vec<pb::Plan>,
}

/// Called once when the engine starts, after its chats are loaded and its
/// snapshot is made: each card starts what it runs beside the engine.
pub(crate) fn start(engine: &Engine) {
    act::start(engine);
    wake::start(engine);
    run::start(engine);
    recovery::start(engine);
    worker_report::start(engine);
}

/// The level of a workspace (section 3). A stored 0 is "You steer", and so
/// is a number that this build does not know: an unknown level never lets
/// Chief act.
// Cards E3002 to E3006 call it; until they are merged only the tests do.
#[allow(dead_code)]
pub(crate) fn level_of(workspace: &pb::Workspace) -> pb::WorkspaceLevel {
    match pb::WorkspaceLevel::try_from(workspace.level) {
        Ok(pb::WorkspaceLevel::ChiefDrafts) => pb::WorkspaceLevel::ChiefDrafts,
        Ok(pb::WorkspaceLevel::ChiefSteers) => pb::WorkspaceLevel::ChiefSteers,
        Ok(pb::WorkspaceLevel::Unspecified | pb::WorkspaceLevel::YouSteer) | Err(_) => pb::WorkspaceLevel::YouSteer,
    }
}

/// The first line of 5.2 for the author of a prompt: none for the owner
/// (an empty author), and none for an agent that starts a chat with
/// `run_agent` (`agent`: its prompt reaches only the chat that the tool
/// made). An author that 2.1 does not name is refused.
pub(crate) fn first_line(author: &str) -> Result<Option<&'static str>, EngineError> {
    match author {
        "" | home::AUTHOR_AGENT => Ok(None),
        AUTHOR_CHIEF => Ok(Some(FROM_CHIEF)),
        AUTHOR_BASTION => Ok(Some(FROM_BASTION)),
        home::AUTHOR_CLI => Ok(Some(FROM_CLI)),
        AUTHOR_VOICE => Ok(Some(FROM_VOICE)),
        _ => Err(EngineError::invalid(
            "the author of a prompt is empty, chief, bastion, cli, agent or voice",
        )),
    }
}

/// The blocks of a prompt with `line` and an empty line before its first
/// text block (5.2). A prompt with no text block gets one, first, that
/// holds the line alone.
pub(crate) fn with_first_line(mut blocks: Vec<pb::PromptBlock>, line: &str) -> Vec<pb::PromptBlock> {
    let first_text = blocks.iter_mut().find_map(|block| match &mut block.block {
        Some(Block::Text(text)) => Some(text),
        _ => None,
    });
    match first_text {
        Some(text) => *text = format!("{line}\n\n{text}"),
        None => blocks.insert(
            0,
            pb::PromptBlock {
                block: Some(Block::Text(line.to_string())),
            },
        ),
    }
    blocks
}

/// True for a request of an agent that is a question to the user or the end
/// of a plan mode, and not a permission (5.3): for a chat of the kind
/// `kind`, by the name of its tool. Only Claude has such tools; the decoders
/// of Codex and of ACP name none of these kinds.
pub(crate) fn is_question(kind: AgentKind, tool_name: &str) -> bool {
    kind == AgentKind::Claude
        && matches!(
            Family::Claude.tool(tool_name).map(|tool| tool.kind),
            Some(pb::ToolKind::Question | pb::ToolKind::PlanExit)
        )
}

/// How the turn of these stored events ended, for `ChiefEvent::TurnEnded`.
/// `None`: no event (the turn has no end here, it ended at a usage limit
/// that the limit rule of the chat handles, or the engine stops).
/// `Some(None)`: it completed. `Some(Some(why))`: it did not.
pub(crate) fn turn_end(events: &[pb::AgentEvent], limit_rule: bool) -> Option<Option<String>> {
    let done = events.iter().rev().find_map(|event| match &event.body {
        Some(EventBody::TurnCompleted(done)) => Some(done),
        _ => None,
    })?;
    if done.limit && limit_rule {
        return None;
    }
    let why = match done.status() {
        pb::TurnStatus::Completed | pb::TurnStatus::Unspecified => return Some(None),
        pb::TurnStatus::Interrupted => "it was interrupted".to_string(),
        pb::TurnStatus::MaxTurns => "it reached its limit of turns".to_string(),
        pb::TurnStatus::Failed if done.error_category == "process_exit" => {
            let reason = events.iter().rev().find_map(|event| match &event.body {
                Some(EventBody::SessionExited(exited)) => Some(exited.reason.as_str()),
                _ => None,
            });
            match reason {
                // After its restart the engine reads the state again.
                Some("engine_stop") => return None,
                Some(reason) if !reason.is_empty() => format!("the process of its agent ended ({reason})"),
                _ => "the process of its agent ended".to_string(),
            }
        }
        pb::TurnStatus::Failed if !done.error_message.is_empty() => done.error_message.clone(),
        pb::TurnStatus::Failed => {
            // As `run_agent` reads it: the last warning or error of the turn.
            let notice = events.iter().rev().find_map(|event| match &event.body {
                Some(EventBody::Notice(notice)) if notice.level() != pb::NoticeLevel::Info => Some(notice.text.clone()),
                _ => None,
            });
            notice.unwrap_or_else(|| "its agent gave no reason".to_string())
        }
    };
    Some(Some(why))
}

/// "→ project / workspace / chat" (section 1, an action as it is shown): a
/// part that is empty is left out.
// Cards E3002 to E3006 call the helpers below; until they are merged only
// the tests do.
#[allow(dead_code)]
pub(crate) fn where_line(project_name: &str, workspace_name: &str, chat_title: &str) -> String {
    let parts: Vec<&str> = [project_name, workspace_name, chat_title]
        .into_iter()
        .filter(|part| !part.is_empty())
        .collect();
    match parts.is_empty() {
        true => "→".to_string(),
        false => format!("→ {}", parts.join(" / ")),
    }
}

/// The answer of a tool of Chief as section 5 bounds it: at most
/// `CHIEF_READ_MAX_BYTES`, a longer one cut at a character border, with
/// "… cut" on its own last line. `chief_tool` cuts every answer with it.
pub(crate) fn cut_answer(text: &str) -> String {
    if text.len() <= CHIEF_READ_MAX_BYTES {
        return text.to_string();
    }
    format!("{}{CUT_LINE}", text::head(text, CHIEF_READ_MAX_BYTES - CUT_LINE.len()))
}

/// The answer of a tool of Chief: a text for the agent.
#[allow(dead_code)]
pub(crate) fn answered(text: impl Into<String>) -> Option<CallOutcome> {
    Some(CallOutcome::Text {
        text: text.into(),
        is_error: false,
    })
}

/// The answer of a tool of Chief that did not do what was asked: the text
/// says why, as an error of the tool.
#[allow(dead_code)]
pub(crate) fn refused(text: impl Into<String>) -> Option<CallOutcome> {
    Some(CallOutcome::Text {
        text: text.into(),
        is_error: true,
    })
}

/// The text argument `name` of a call. `Err`: the text of the tool error,
/// for an argument that is missing, empty or no text.
#[allow(dead_code)]
pub(crate) fn argument<'a>(arguments: &'a Value, name: &str) -> Result<&'a str, String> {
    match arguments.get(name).and_then(Value::as_str) {
        Some(text) if !text.is_empty() => Ok(text),
        _ => Err(format!("{name} is needed: a text.")),
    }
}

/// The text argument `name` of a call that may be left out: `None` when it
/// is missing, null or empty. `Err`: the text of the tool error, for an
/// argument that is no text.
#[allow(dead_code)]
pub(crate) fn optional_argument<'a>(arguments: &'a Value, name: &str) -> Result<Option<&'a str>, String> {
    match arguments.get(name) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(text)) => Ok(Some(text.as_str()).filter(|text| !text.is_empty())),
        Some(_) => Err(format!("{name} must be a text.")),
    }
}

/// The list argument `name` of a call, each entry a text: empty when it is
/// missing or null. `Err`: the text of the tool error, for an argument that
/// is no list of texts.
#[allow(dead_code)]
pub(crate) fn list_argument(arguments: &Value, name: &str) -> Result<Vec<String>, String> {
    let wrong = || format!("{name} must be a list of texts.");
    match arguments.get(name) {
        None | Some(Value::Null) => Ok(Vec::new()),
        Some(Value::Array(entries)) => entries
            .iter()
            .map(|entry| entry.as_str().map(str::to_string).ok_or_else(wrong))
            .collect(),
        Some(_) => Err(wrong()),
    }
}

/// The error text of section 5 for an ID that names nothing: it says so
/// and names `overview`. `what` is "workspace", "chat", "project" or "plan".
#[allow(dead_code)]
pub(crate) fn unknown_id(what: &str, id: &str) -> String {
    format!(
        "No {what} {}. Call {} for the IDs.",
        text::head(id, EVENT_NAME_MAX_BYTES),
        ChiefTool::Overview.name()
    )
}

/// A tool of Chief as the hub lists it: offered, and never asked about by
/// the hub itself (the four tools that ask do it in their call, 5.2).
/// `read_only`: it only reads, so `tools/list` gives it `readOnlyHint` (5.1).
#[allow(dead_code)]
pub(crate) fn hub_tool(tool: ChiefTool, description: &str, input_schema: Value, read_only: bool) -> HubTool {
    HubTool {
        hub_name: tool.name().to_string(),
        description: description.to_string(),
        input_schema,
        kind: HubToolKind::Chief(tool),
        offered: true,
        why: String::new(),
        asks: false,
        read_only,
    }
}

/// The hub tools of a chat with those of part 30 (4.3 rule 3): `chief`
/// right after `send_feedback`, and for a thread neither `run_agent` nor
/// `device_run`.
pub(crate) fn place_tools(mut tools: Vec<HubTool>, chief: Vec<HubTool>, thread: bool) -> Vec<HubTool> {
    if thread {
        tools.retain(|tool| !matches!(tool.kind, HubToolKind::RunAgent | HubToolKind::DeviceRun));
    }
    let after_feedback = tools
        .iter()
        .position(|tool| tool.kind == HubToolKind::SendFeedback)
        .map_or(tools.len(), |at| at + 1);
    tools.splice(after_feedback..after_feedback, chief);
    tools
}

impl Engine {
    /// True for a thread: a chat of the workspace of Chief's project
    /// (section 1). False when the workspace or its project cannot be read:
    /// Chief's tools are offered to no chat that is not known to be a thread.
    pub(crate) fn is_thread(&self, chat: &pb::Chat) -> bool {
        let project = self
            .workspace(&chat.workspace_id)
            .and_then(|workspace| self.project(&workspace.project_id));
        match project {
            Ok(project) => project.chief,
            Err(error) => {
                if error.code != pb::ErrorCode::NotFound {
                    tracing::error!(code = ?error.code, "the project of a chat could not be read: it gets no tool of Chief");
                }
                false
            }
        }
    }

    /// The hub tools of part 30 of a chat (4.3 rule 3): for a thread, the
    /// tools of sections 5, 7 and 8 in the order of the contract; for the
    /// chat of the reviewer of a review step that runs, `review_verdict`
    /// (8.6); for any other chat none, so a call of one is an unknown tool.
    pub(crate) fn chief_tools(&self, chat: &pb::Chat) -> Vec<HubTool> {
        if self.is_thread(chat) {
            return [read::tools(), act::tools(), wake::tools(), plan::tools()].concat();
        }
        match run::is_reviewer(self, &chat.chat_id) {
            true => vec![run::review_tool()],
            false => Vec::new(),
        }
    }

    /// The hub tools of `chat` for `hub_call_steps`: `tools` (those of
    /// `offered_hub_tools`, with `send_feedback`) and `chief_tools`, placed
    /// by `place_tools`.
    pub(crate) fn with_chief_tools(&self, chat: &pb::Chat, tools: Vec<HubTool>) -> Vec<HubTool> {
        place_tools(tools, self.chief_tools(chat), self.is_thread(chat))
    }

    /// Runs one call of a tool of part 30 of `chat`, for `hub_call_steps`,
    /// as `run_agent` runs its own: `None` when the call ended and the agent
    /// no longer waits. Every text answer is cut by `cut_answer`.
    pub(crate) async fn chief_tool(&self, tool: ChiefTool, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let outcome = match tool {
            ChiefTool::Overview | ChiefTool::ReadWorkspace | ChiefTool::ReadChat | ChiefTool::ReadDiff => {
                read::call(self, tool, chat, arguments, guard).await
            }
            ChiefTool::Send
            | ChiefTool::StartWorkspace
            | ChiefTool::StartChat
            | ChiefTool::StopChat
            | ChiefTool::OpenPullRequest
            | ChiefTool::PushBranch
            | ChiefTool::MergePullRequest
            | ChiefTool::ArchiveWorkspace
            | ChiefTool::SaveIdea => act::call(self, tool, chat, arguments, guard).await,
            ChiefTool::AnswerQuestion | ChiefTool::AskOwner | ChiefTool::ReportResult => {
                wake::call(self, tool, chat, arguments, guard).await
            }
            ChiefTool::ProposePlan | ChiefTool::ChangePlan | ChiefTool::ReadPlan | ChiefTool::StartPlan | ChiefTool::StopPlan => {
                plan::call(self, tool, chat, arguments, guard).await
            }
            ChiefTool::ReviewVerdict => run::verdict(self, chat, arguments, guard).await,
        };
        match outcome {
            Some(CallOutcome::Text { text, is_error }) => Some(CallOutcome::Text {
                text: cut_answer(&text),
                is_error,
            }),
            other => other,
        }
    }

    /// Chief's home, from the store: its project and the one workspace of
    /// it. `None` until `open_chief` made both.
    pub(crate) fn chief_home(&self) -> Result<Option<pb::ChiefHome>, EngineError> {
        self.store(|s| {
            let Some(project) = s.chief_project()? else {
                return Ok(None);
            };
            let workspace = s.workspaces_of(&project.project_id)?.into_iter().next();
            Ok(workspace.map(|workspace| pb::ChiefHome {
                project_id: project.project_id,
                workspace_id: workspace.workspace_id,
            }))
        })
    }

    /// What `publish_everything` puts in the snapshot of a start (2.3):
    /// Chief's home when it is made, the actions that are `HELD` or `DRAFT`,
    /// the open items, the plans that are `PROPOSED` or `RUNNING`.
    pub(crate) fn chief_snapshot(&self) -> Result<ChiefSnapshot, EngineError> {
        let home = self.chief_home()?;
        let (actions, items, plans) = self.store(|s| Ok((s.open_actions()?, s.open_items()?, s.open_plans()?)))?;
        Ok(ChiefSnapshot {
            home,
            actions,
            items,
            plans,
        })
    }

    /// Puts Chief's home in `HostSnapshot.chief` (4.1 rule 4). No event
    /// carries it: an app gets it as the answer of `open_chief`, and Chief's
    /// project and workspace come with their own events.
    // Cards E3001 to E3006 call the methods below; until they are merged
    // only the tests do.
    #[allow(dead_code)]
    pub(crate) fn publish_chief_home(&self, home: &pb::ChiefHome) {
        self.registry().publish(|snapshot| {
            snapshot.chief = Some(home.clone());
            None
        });
    }

    /// Stores an action, then publishes it (2.3): in `chief_actions` while
    /// it is `HELD` or `DRAFT`, out of it else, and the event
    /// `chief_action_upserted` each time, so one that left its open set
    /// comes once more with its last state. `Err`: it was not stored, and
    /// nothing was published.
    #[allow(dead_code)]
    pub(crate) fn publish_chief_action(&self, action: &pb::ChiefAction) -> Result<(), EngineError> {
        self.publish_action_with_requests(action, &Value::Null, None)
    }

    fn publish_action_with_requests(&self, action: &pb::ChiefAction, arguments: &Value, marker: Option<&str>) -> Result<(), EngineError> {
        let mut requests = Vec::new();
        if let Some(raw) = arguments.get("requests") {
            let invalid = || EngineError::invalid("Link the assignment to delivered messages in this Chief conversation.");
            if arguments["requires_worker_report"].as_bool() != Some(true) || action.kind() == pb::ChiefActionKind::StopChat {
                return Err(invalid());
            }
            for record in raw.as_array().ok_or_else(invalid)? {
                let title = record["title"].as_str().ok_or_else(invalid)?.trim();
                let mut links = vec![pb::ChiefWorkLink {
                    kind: pb::ChiefLinkKind::Action as i32,
                    action_id: action.action_id.clone(),
                    ..Default::default()
                }];
                for id in record["prompts"].as_array().ok_or_else(invalid)? {
                    links.push(pb::ChiefWorkLink {
                        kind: pb::ChiefLinkKind::Message as i32,
                        chat_id: action.thread_id.clone(),
                        prompt_id: id.as_str().ok_or_else(invalid)?.into(),
                        ..Default::default()
                    });
                }
                requests.push(pb::ChiefRequest {
                    title: history::label(title),
                    links,
                    ..Default::default()
                });
            }
        }
        self.store(|s| s.put_action_with_requests(action, &requests, marker))?;
        let open = matches!(action.state(), pb::ChiefActionState::Held | pb::ChiefActionState::Draft);
        self.registry().publish(|snapshot| {
            match open {
                true => upsert(&mut snapshot.chief_actions, action, |old| old.action_id == action.action_id),
                false => snapshot.chief_actions.retain(|old| old.action_id != action.action_id),
            }
            Some(Event::ChiefActionUpserted(action.clone()))
        });
        Ok(())
    }

    /// Stores an item, then publishes it: in `chief_items` while it has no
    /// answer (`answered_ms` 0), out of it else, and the event
    /// `chief_item_upserted` each time. `Err`: it was not stored, and
    /// nothing was published.
    #[allow(dead_code)]
    pub(crate) fn publish_chief_item(&self, item: &pb::ChiefItem) -> Result<(), EngineError> {
        self.store(|s| s.put_chief_item(item))?;
        self.publish_stored_chief_item(item);
        Ok(())
    }

    fn publish_stored_chief_item(&self, item: &pb::ChiefItem) {
        let open = item.answered_ms == 0;
        self.registry().publish(|snapshot| {
            match open {
                true => upsert(&mut snapshot.chief_items, item, |old| old.item_id == item.item_id),
                false => snapshot.chief_items.retain(|old| old.item_id != item.item_id),
            }
            Some(Event::ChiefItemUpserted(item.clone()))
        });
    }

    /// Stores a plan, then publishes it: in `plans` while it is `PROPOSED`
    /// or `RUNNING`, out of it else, and the event `plan_upserted` each
    /// time. `Err`: it was not stored, and nothing was published.
    #[allow(dead_code)]
    pub(crate) fn publish_plan(&self, plan: &pb::Plan) -> Result<(), EngineError> {
        self.publish_plan_with_requests(plan, &[], None)
    }

    fn publish_plan_with_requests(
        &self,
        plan: &pb::Plan,
        requests: &[pb::ChiefRequest],
        resolution: Option<(&str, &str)>,
    ) -> Result<(), EngineError> {
        let mut current;
        let plan = if plan.requires_worker_reports {
            current = plan.clone();
            let previous = self.store(|s| s.plan(&plan.plan_id))?;
            current.work_revision = previous.as_ref().map(|stored| stored.work_revision.clone()).unwrap_or_default();
            if current.work_revision.is_empty() || previous.as_ref() != Some(&current) {
                current.work_revision = bastion_protocol::ids::new_id().into_bytes();
            }
            plan::fits(&current)?;
            &current
        } else {
            plan
        };
        self.store(|s| s.put_plan_with_details(plan, requests, resolution))?;
        let open = matches!(plan.state(), pb::PlanState::Proposed | pb::PlanState::Running);
        self.registry().publish(|snapshot| {
            match open {
                true => upsert(&mut snapshot.plans, plan, |old| old.plan_id == plan.plan_id),
                false => snapshot.plans.retain(|old| old.plan_id != plan.plan_id),
            }
            Some(Event::PlanUpserted(plan.clone()))
        });
        Ok(())
    }

    /// Sends an event to every receiver of `chief_events`. With no receiver
    /// it is dropped: nobody listens yet.
    pub(crate) fn chief_event(&self, event: ChiefEvent) {
        // The only error of a broadcast send is "no receiver".
        let _ = self.inner.chief.events.send(event);
    }

    /// Subscribes to the events of part 30, from now on.
    #[allow(dead_code)]
    pub(crate) fn chief_events(&self) -> broadcast::Receiver<ChiefEvent> {
        self.inner.chief.events.subscribe()
    }

    /// Sends `ChiefEvent::TurnEnded` for a turn that ended: `chats.rs`
    /// calls it after the chat is published, for every frame of the agent,
    /// with what `turn_end` gave for the stored events of the turn when no
    /// prompt of the chat waited. `None`: no turn ended, nothing to do.
    pub(crate) fn chief_turn_ended(&self, chat_id: &str, workspace_id: &str, ended: Option<Option<String>>) {
        let Some(failed) = ended else { return };
        // A turn writes files: its workspace's git is read again now, not up
        // to `GIT_STATE_INTERVAL` later, so the stage and the lines that
        // Chief reads next are those of the turn (live test I3001). Only at
        // the end of a turn: every frame would run git without a pause.
        match self.workspace(workspace_id) {
            Ok(workspace) => self.inner.git.wake(&workspace.project_id),
            Err(error) => tracing::warn!(%error, workspace = workspace_id, "the git of a workspace whose turn ended is not read again now"),
        }
        self.chief_event(ChiefEvent::TurnEnded {
            chat_id: chat_id.to_string(),
            workspace_id: workspace_id.to_string(),
            failed,
        });
    }

    /// Adds a line to the lines that wait for a thread (section 6): in
    /// memory, in order, at most `CHIEF_WAKE_LINES_MAX`; past that the
    /// oldest line is dropped and counted. A line for an ID that is no
    /// thread (no chat of Chief's workspace: it never was one, or its chat
    /// was removed) is dropped, with what waited for that ID (rule 2). A
    /// line longer than `CHIEF_WAKE_ANSWER_BYTES` and 1,024 bytes is cut at
    /// a character border and ends with "… cut". Then `wake::added` tells
    /// the sender of the wakes (card E3004), which sends them when the
    /// thread has no turn running and no prompt waiting.
    ///
    /// It reads the store: never call it inside a `store` closure.
    #[allow(dead_code)]
    pub(crate) fn chief_wake(&self, thread_id: &str, line: &str) {
        self.queue_chief_wake(thread_id, line, None);
    }

    fn chief_wake_line(line: &str) -> String {
        // The first bytes of the last answer of a turn, and the rest of
        // its line: where, how it ended, the stage and `next`.
        const LINE_MAX_BYTES: usize = bastion_core::limits::CHIEF_WAKE_ANSWER_BYTES + 1_024;
        // On the line itself: a wake has one line for each thing.
        const CUT: &str = " … cut";
        match line.len() > LINE_MAX_BYTES {
            true => format!("{}{CUT}", text::head(line, LINE_MAX_BYTES - CUT.len())),
            false => line.to_string(),
        }
    }

    fn queue_chief_wake(&self, thread_id: &str, line: &str, source: Option<ChiefNoticeId>) {
        if !wake::is_thread_id(self, thread_id) {
            self.chief_wake_take(thread_id);
            tracing::debug!("a wake for a chat that is no thread was dropped");
            return;
        }
        let line = Self::chief_wake_line(line);
        {
            let mut wakes = lock(&self.inner.chief.wakes);
            let waiting = wakes.entry(thread_id.to_string()).or_default();
            if source.is_some() && waiting.sources.contains(&source) {
                return;
            }
            // Never let transient traffic evict an answer. When every slot
            // holds a notice, the rest stay in the store until the next drain.
            if waiting.lines.len() == CHIEF_WAKE_LINES_MAX {
                let Some(index) = waiting.sources.iter().position(Option::is_none) else {
                    waiting.dropped += usize::from(source.is_none());
                    return;
                };
                waiting.lines.remove(index);
                waiting.sources.remove(index);
                waiting.dropped += 1;
            }
            waiting.lines.push_back(line);
            waiting.sources.push_back(source);
            // Recorded under `wakes` so a concurrent `chief_wake_take` cannot
            // delete `memory.threads` after this insert and strand the line.
            wake::added_locked(self, thread_id);
        }
        wake::notify(self);
    }

    /// Takes the lines that wait for a thread, oldest first, and leaves
    /// none: the entry of the thread goes with them, here and in the
    /// memory of the sender (`wake::taken`). When older lines were dropped,
    /// the first line says how many: "… N earlier events dropped". Empty:
    /// nothing waits.
    #[allow(dead_code)]
    pub(crate) fn chief_wake_take(&self, thread_id: &str) -> Vec<String> {
        self.chief_wake_batch(thread_id, false).0
    }

    /// Take one durable notice or the ordinary batch. Keep fresh arrivals
    /// out of a batch whose identity was chosen before a restart.
    fn chief_wake_batch(&self, thread_id: &str, sending: bool) -> (Vec<String>, Option<ChiefNoticeId>) {
        let waiting = {
            let mut wakes = lock(&self.inner.chief.wakes);
            if sending
                && let Some(waiting) = wakes.get_mut(thread_id)
                && let Some(index) = waiting.sources.iter().position(Option::is_some)
            {
                let source = waiting.sources.remove(index).flatten();
                let lines = waiting.lines.remove(index).into_iter().collect();
                if waiting.lines.is_empty() && waiting.dropped == 0 {
                    wakes.remove(thread_id);
                    wake::taken(self, thread_id);
                } else {
                    wake::added_locked(self, thread_id);
                }
                return (lines, source);
            }
            let waiting = wakes.remove(thread_id);
            wake::taken(self, thread_id);
            waiting
        };
        let Some(waiting) = waiting else {
            return (Vec::new(), None);
        };
        let dropped = match waiting.dropped {
            0 => None,
            1 => Some("… 1 earlier event dropped".to_string()),
            count => Some(format!("… {count} earlier events dropped")),
        };
        (dropped.into_iter().chain(waiting.lines).collect(), None)
    }
}
