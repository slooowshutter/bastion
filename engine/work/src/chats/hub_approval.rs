//! Card E411 (lead). The engine asks the owner before an outside tool or
//! `run_agent` runs (CONTRACTS-4.md section 9).
//!
//! The question is the note `hub_approval` in the journal of the chat
//! (`request_id` `hub-<UUID v4>`, `tool_name` `mcp__bastion__<hub name>`,
//! `title` `<server name>: <tool name as the server gave it>` or `Run another
//! agent`, `description`, `input`, `server`). The decoder makes
//! `approval_requested` from it with the options `ALLOW_ONCE`,
//! `ALLOW_ALWAYS` and `DENY`. The answer writes the note `approval` and no
//! line to the agent.
//!
//! In the approval mode `AUTO` of the chat (CONTRACTS-12.md 9.6, card
//! E1203; `Engine::runs_unasked`), an outside tool of a chat of Claude,
//! Codex or OpenCode asks nothing: it runs as in `ALWAYS`, and the hub
//! (`hub_call_steps`) does not come here. `run_agent` still asks, and
//! `device_run` keeps the device's card.
//!
//! A question that waits has a waiter in `Inner::questions`, by its
//! `request_id`. Whoever takes the waiter first decides: the answer of the
//! owner, the time limit, or an end of the call (5.3). The one that takes it writes the note
//! `approval`, and only while the chat still holds the question as pending
//! (the decoder already ended it at a turn end or a process end).
//!
//! Part 30 (CONTRACTS-30.md 5.2), card E3003: a tool of Chief that cannot be
//! undone asks with `ask_once`, from its own call, in every approval mode
//! and whatever the tool states say. Its question has a title and words of
//! its own, and the options `ALLOW_ONCE` and `DENY` only: `ALLOW_ALWAYS` is
//! not offered, an answer with it is refused, and no row `always` is written.

use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard};

use bastion_agent::hub::{CallOutcome, MCP_TOOL_PREFIX};
use bastion_agent::journal::Source;
use bastion_agent::notes;
use bastion_agent::tools::{HubTool, HubToolKind};
use bastion_core::EngineError;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::host_event::Event;
use bastion_store::ToolStateRow;
use serde_json::Value;
use tokio::sync::oneshot;

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, now_ms};

/// The text of a denied call (9 rule 3).
const DENIED: &str = "The owner denied this tool call.";

/// The text of a question that could not be asked or answered.
const NOT_ASKED: &str = "Bastion could not ask the owner. The tool did not run.";

/// What a question gave.
pub(crate) enum Asked {
    /// `ALLOW_ONCE` or `ALLOW_ALWAYS` (which wrote the row `always` at the
    /// scope of the row that decided the state, the workspace row when there
    /// is one, else the organization; then `ToolMemory`, `tools_changed` and
    /// the hook `Engine::tools_changed`, 9 rule 3): the call runs.
    Run,
    /// `DENY`, no answer in `HUB_APPROVAL_WAIT`, or a question that could not
    /// be asked or answered: this outcome is the reply.
    Reply(CallOutcome),
    /// The call ended by one of the ways of 5.3 (the note `approval` with
    /// `CANCELLED` by `AGENT`), or no turn was open to ask in: no reply is
    /// written.
    Ended,
}

/// The answer of the owner, handed to the call that waits.
struct Answered {
    outcome: pb::ApprovalOutcome,
    message: String,
}

/// A question that waits.
struct Waiter {
    chat_id: String,
    hub_name: String,
    /// Part 30: the question of `ask_once`. `ALLOW_ALWAYS` does not answer it.
    once: bool,
    answer: oneshot::Sender<Answered>,
}

/// What one question says. `once`: it is the question of `ask_once`.
struct Question<'a> {
    hub_name: &'a str,
    title: &'a str,
    description: &'a str,
    server: &'a str,
    once: bool,
}

/// The questions of the engine that wait, by `request_id`. A field of the
/// engine, so they end with it.
#[derive(Default)]
pub(crate) struct Questions {
    waiting: Mutex<HashMap<String, Waiter>>,
}

impl Questions {
    /// A poisoned lock only means that another thread panicked while it
    /// held it; the map is still whole.
    fn lock(&self) -> MutexGuard<'_, HashMap<String, Waiter>> {
        crate::helpers::lock(&self.waiting)
    }

    /// Takes the waiter of a question: true for the one that decides.
    fn take(&self, request_id: &str) -> bool {
        self.lock().remove(request_id).is_some()
    }
}

/// Removes the waiter of a question when `ask` ends in any way. When its
/// task is dropped (an engine stop, the end of its connection task) while
/// the question still waits, nobody decided: the question is closed as
/// ended by the agent, so a late answer finds nothing.
struct Asking {
    engine: Engine,
    chat_id: String,
    request_id: String,
}

impl Drop for Asking {
    fn drop(&mut self) {
        if !self.engine.inner.questions.take(&self.request_id) {
            return;
        }
        let Ok(runtime) = tokio::runtime::Handle::try_current() else {
            tracing::warn!(chat = %self.chat_id, "an engine question was dropped with no runtime to close it");
            return;
        };
        let (engine, chat_id, request_id) = (self.engine.clone(), self.chat_id.clone(), self.request_id.clone());
        runtime.spawn(async move {
            close(
                &engine,
                &chat_id,
                &request_id,
                pb::ApprovalOutcome::Cancelled,
                pb::ApprovalBy::Agent,
            )
            .await;
        });
    }
}

fn not_asked() -> Asked {
    Asked::Reply(CallOutcome::Text {
        text: NOT_ASKED.to_string(),
        is_error: true,
    })
}

/// Asks the question of `tool` with `arguments` in the chat, and waits for
/// its answer, at most `HUB_APPROVAL_WAIT` (from `Waits`), or until
/// `guard.ended()`. No answer in time: the note `approval` with `EXPIRED` by
/// `TIME_LIMIT`, and the reply "Nobody answered in <n> minutes. The tool did
/// not run.". `DENY`: "The owner denied this tool call." and, when the
/// message is not empty, a line end and the message. No open turn (it
/// ended, or the owner stopped it, before the call came here): nothing is
/// asked, and the call ends.
pub(crate) async fn ask(engine: &Engine, chat_id: &str, tool: &HubTool, arguments: &Value, guard: &CallGuard) -> Asked {
    let (title, server) = match &tool.kind {
        HubToolKind::Outside { server, tool } => (format!("{server}: {tool}"), server.clone()),
        _ => ("Run another agent".to_string(), "bastion".to_string()),
    };
    let question = Question {
        hub_name: &tool.hub_name,
        title: &title,
        description: &tool.description,
        server: &server,
        once: false,
    };
    ask_question(engine, chat_id, question, arguments, guard).await
}

/// Part 30 (CONTRACTS-30.md 5.2): the question of the tool `hub_name` of
/// Chief, one that cannot be undone, in the thread `chat_id`. As `ask`, with
/// its own `title` and with `words`, the whole of what will happen, as its
/// description. It offers `ALLOW_ONCE` and `DENY` only. The caller asks at
/// every call: nothing here reads the approval mode or a tool state.
pub(crate) async fn ask_once(
    engine: &Engine,
    chat_id: &str,
    hub_name: &str,
    title: &str,
    words: &str,
    arguments: &Value,
    guard: &CallGuard,
) -> Asked {
    let question = Question {
        hub_name,
        title,
        description: words,
        server: "bastion",
        once: true,
    };
    ask_question(engine, chat_id, question, arguments, guard).await
}

/// `ask` and `ask_once`: writes the question and waits for its answer.
async fn ask_question(engine: &Engine, chat_id: &str, question: Question<'_>, arguments: &Value, guard: &CallGuard) -> Asked {
    let Question {
        hub_name,
        title,
        description,
        server,
        once,
    } = question;
    let request_id = format!("hub-{}", new_id());
    let (sender, mut answer) = oneshot::channel();
    let questions = &engine.inner.questions;
    let _asking = Asking {
        engine: engine.clone(),
        chat_id: chat_id.to_string(),
        request_id: request_id.clone(),
    };
    let waiter = Waiter {
        chat_id: chat_id.to_string(),
        hub_name: hub_name.to_string(),
        once,
        answer: sender,
    };
    let tool_name = format!("{MCP_TOOL_PREFIX}{hub_name}");
    let note = match once {
        true => notes::hub_approval_once(&request_id, &tool_name, title, description, arguments, server),
        false => notes::hub_approval(&request_id, &tool_name, title, description, arguments, server),
    };
    match write_question(engine, chat_id, &request_id, waiter, &note).await {
        Ok(true) => {}
        Ok(false) => {
            tracing::info!(chat = chat_id, tool = %hub_name, "an engine question came with no open turn: the call ends");
            return Asked::Ended;
        }
        Err(error) => {
            tracing::error!(%error, chat = chat_id, tool = %hub_name, "an engine question could not be asked");
            return not_asked();
        }
    }
    let wait = engine.inner.waits.hub_approval;
    // The end of the call is looked at first, so that nothing runs after it.
    tokio::select! {
        biased;
        _ = guard.ended() => {
            if questions.take(&request_id) {
                close(engine, chat_id, &request_id, pb::ApprovalOutcome::Cancelled, pb::ApprovalBy::Agent).await;
                return Asked::Ended;
            }
        }
        answered = &mut answer => return answered_or_closed(engine, chat_id, &request_id, answered.ok()).await,
        _ = tokio::time::sleep(wait) => {
            if questions.take(&request_id) {
                close(engine, chat_id, &request_id, pb::ApprovalOutcome::Expired, pb::ApprovalBy::TimeLimit).await;
                tracing::info!(chat = chat_id, tool = %hub_name, "an engine question expired");
                return Asked::Reply(CallOutcome::Text {
                    text: format!("Nobody answered in {} minutes. The tool did not run.", wait.as_secs() / 60),
                    is_error: true,
                });
            }
        }
    }
    // The owner's answer took the waiter first: it counts.
    answered_or_closed(engine, chat_id, &request_id, answer.await.ok()).await
}

/// What an answer gives. `None`: the answer took the waiter but could not
/// be written; the question is closed when it is still pending, and the
/// agent is told that the tool did not run.
async fn answered_or_closed(engine: &Engine, chat_id: &str, request_id: &str, answered: Option<Answered>) -> Asked {
    match answered {
        Some(Answered {
            outcome: pb::ApprovalOutcome::AllowOnce | pb::ApprovalOutcome::AllowAlways,
            ..
        }) => Asked::Run,
        Some(Answered { message, .. }) => Asked::Reply(CallOutcome::Text {
            text: if message.is_empty() {
                DENIED.to_string()
            } else {
                format!("{DENIED}\n{message}")
            },
            is_error: true,
        }),
        None => {
            close(engine, chat_id, request_id, pb::ApprovalOutcome::Cancelled, pb::ApprovalBy::Agent).await;
            not_asked()
        }
    }
}

/// Under the lock of the chat: with a turn open and not stopped by the
/// owner, the waiter goes in, then the note `hub_approval`, its events, and
/// the chat published. False, with nothing written, when no such turn is
/// open. The check and the note are under one lock, so a turn end cannot
/// come between them.
async fn write_question(engine: &Engine, chat_id: &str, request_id: &str, waiter: Waiter, note: &[u8]) -> Result<bool, EngineError> {
    let chat = engine.chat(chat_id)?;
    let mut st = chat.state.lock().await;
    if !st.turn.as_ref().is_some_and(|turn| !turn.interrupted) {
        return Ok(false);
    }
    engine.inner.questions.lock().insert(request_id.to_string(), waiter);
    engine.record(&chat, &mut st, Source::Engine, note)?;
    engine.publish_chat(&mut st);
    Ok(true)
}

/// The note `approval` of a question that the time limit or an end took,
/// when the chat still holds it as pending.
async fn close(engine: &Engine, chat_id: &str, request_id: &str, outcome: pb::ApprovalOutcome, by: pb::ApprovalBy) {
    let written = async {
        let chat = engine.chat(chat_id)?;
        let mut st = chat.state.lock().await;
        if st.pending.iter().any(|pending| pending.request_id == request_id) {
            engine.record(&chat, &mut st, Source::Engine, &notes::approval(request_id, outcome, by))?;
            engine.publish_chat(&mut st);
        }
        Ok::<(), EngineError>(())
    };
    if let Err(error) = written.await {
        tracing::error!(%error, chat = chat_id, "the end of an engine question could not be written");
    }
}

/// `answer_approval` of a request whose ID starts with `hub-` (9 rule 3).
/// A request that does not wait: `done`, nothing changes. `ALLOW_SESSION`, or
/// a `choice_id`: `INVALID_ARGUMENT`. `ALLOW_ALWAYS` for a question of
/// `ask_once` (part 30): `INVALID_ARGUMENT` too, nothing is written and the
/// question still waits.
///
/// Under the lock of the chat, the answer first checks that the question is
/// still pending and takes its waiter; only then it writes "Always", the
/// note `approval`, and hands the answer over. An answer that comes after
/// the time limit or an end changes nothing (9 rule 5). When a write fails,
/// the waiter is dropped: the call then tells the agent that the tool did
/// not run.
pub(crate) async fn answer_engine_question(engine: &Engine, answer: &pb::AnswerApproval) -> Result<(), EngineError> {
    let outcome = match pb::ApprovalOption::try_from(answer.decision) {
        Ok(pb::ApprovalOption::AllowOnce) => pb::ApprovalOutcome::AllowOnce,
        Ok(pb::ApprovalOption::AllowAlways) => pb::ApprovalOutcome::AllowAlways,
        Ok(pb::ApprovalOption::Deny) => pb::ApprovalOutcome::Deny,
        _ => {
            return Err(EngineError::invalid(
                "an engine question is answered with ALLOW_ONCE, ALLOW_ALWAYS or DENY",
            ));
        }
    };
    if !answer.choice_id.is_empty() {
        return Err(EngineError::invalid("an engine question has no choice"));
    }
    let chat = engine.chat(&answer.chat_id)?;
    let mut st = chat.state.lock().await;
    if !st.pending.iter().any(|pending| pending.request_id == answer.request_id) {
        return Ok(());
    }
    let waiter = {
        let mut waiting = engine.inner.questions.lock();
        match waiting.get(&answer.request_id) {
            // Part 30: what cannot be undone is never allowed for always.
            Some(waiter) if waiter.chat_id == answer.chat_id && waiter.once && outcome == pb::ApprovalOutcome::AllowAlways => {
                return Err(EngineError::invalid("this question is answered with ALLOW_ONCE or DENY"));
            }
            Some(waiter) if waiter.chat_id == answer.chat_id => waiting.remove(&answer.request_id),
            // Another device was first, or the question is over.
            _ => None,
        }
    };
    let Some(waiter) = waiter else {
        return Ok(());
    };
    if outcome == pb::ApprovalOutcome::AllowAlways {
        write_always(engine, &chat.workspace_id, &waiter.hub_name).await?;
    }
    engine.record(
        &chat,
        &mut st,
        Source::Engine,
        &notes::approval(&answer.request_id, outcome, pb::ApprovalBy::User),
    )?;
    engine.publish_chat(&mut st);
    drop(st);
    // The call no longer waits when its sender is gone: nothing to hand over then.
    let _ = waiter.answer.send(Answered {
        outcome,
        message: answer.message.clone(),
    });
    Ok(())
}

/// "Always" (9 rule 3): the row `hub:<hub name>` = `always` at the scope of
/// the row that decided the state: the workspace row of the chat when there
/// is one for that key, else the organization. Then `tools_changed` and the
/// hook of 10.6 rule 2.
async fn write_always(engine: &Engine, workspace_id: &str, hub_name: &str) -> Result<(), EngineError> {
    let workspace = engine.workspace(workspace_id)?;
    let organization_id = engine.project(&workspace.project_id)?.organization_id;
    let key = format!("hub:{hub_name}");
    let memory = engine.tool_memory().await?;
    let scope = engine.store(|s| {
        let has_row = s
            .tool_states()?
            .iter()
            .any(|row| row.organization_id == organization_id && row.workspace_id == workspace_id && row.key == key);
        let scope = if has_row { workspace_id } else { "" };
        s.set_tool_state(&ToolStateRow {
            organization_id: organization_id.clone(),
            workspace_id: scope.to_string(),
            key: key.clone(),
            state: "always".to_string(),
            changed_ms: now_ms(),
        })?;
        memory.set_tool_state(&organization_id, scope, &key, Some(pb::ToolState::Always));
        Ok(scope.to_string())
    })?;
    engine.registry().publish(|_| {
        Some(Event::ToolsChanged(pb::ToolsChanged {
            organization_id: organization_id.clone(),
            workspace_id: scope.clone(),
        }))
    });
    engine.tools_changed(&organization_id, &scope);
    Ok(())
}
