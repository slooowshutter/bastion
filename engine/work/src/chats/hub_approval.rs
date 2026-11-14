//! Card E411 (lead). The engine asks the owner before an outside tool or
//! `run_agent` runs (CONTRACTS-4.md section 9).
//!
//! The question is the note `hub_approval` in the journal of the chat
//! (`request_id` `hub-<UUID v4>`, `tool_name` `mcp__pitwall__<hub name>`,
//! `title` `<server name>: <tool name as the server gave it>` or `Run another
//! agent`, `description`, `input`, `server`). The decoder makes
//! `approval_requested` from it with the options `ALLOW_ONCE`,
//! `ALLOW_ALWAYS` and `DENY`. The answer writes the note `approval` and no
//! line to the agent.
//!
//! A question that waits has a waiter here, by its `request_id`. Whoever
//! takes the waiter first decides: the answer of the owner, the time limit,
//! or an end of the call (5.3). The one that takes it writes the note
//! `approval`, and only while the chat still holds the question as pending
//! (the decoder already ended it at a turn end or a process end).

use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard, OnceLock, PoisonError};

use pitwall_agent::hub::CallOutcome;
use pitwall_agent::journal::Source;
use pitwall_agent::notes;
use pitwall_agent::tools::{HubTool, HubToolKind};
use pitwall_core::EngineError;
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;
use pitwall_store::ToolStateRow;
use serde_json::Value;
use tokio::sync::oneshot;

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, now_ms};

/// The text of a denied call (9 rule 3).
const DENIED: &str = "The owner denied this tool call.";

/// What a question gave.
pub(crate) enum Asked {
    /// `ALLOW_ONCE` or `ALLOW_ALWAYS` (which wrote the row `always` at the
    /// scope of the row that decided the state, the workspace row when there
    /// is one, else the organization; then `ToolMemory`, `tools_changed` and
    /// the hook `Engine::tools_changed`, 9 rule 3): the call runs.
    Run,
    /// `DENY`, or no answer in `HUB_APPROVAL_WAIT`: this outcome is the reply.
    Reply(CallOutcome),
    /// The call ended by one of the ways of 5.3 (the note `approval` with
    /// `CANCELLED` by `AGENT`): no reply is written.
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
    answer: oneshot::Sender<Answered>,
}

/// The questions that wait, of every engine of the process, by `request_id`
/// (a random UUID, so two engines never share a key).
fn waiting() -> MutexGuard<'static, HashMap<String, Waiter>> {
    static WAITING: OnceLock<Mutex<HashMap<String, Waiter>>> = OnceLock::new();
    WAITING.get_or_init(Default::default).lock().unwrap_or_else(PoisonError::into_inner)
}

/// Asks the question of `tool` with `arguments` in the chat, and waits for
/// its answer, at most `HUB_APPROVAL_WAIT` (from `Waits`), or until
/// `guard.ended()`. No answer in time: the note `approval` with `EXPIRED` by
/// `TIME_LIMIT`, and the reply "Nobody answered in <n> minutes. The tool did
/// not run.". `DENY`: "The owner denied this tool call." and, when the
/// message is not empty, a line end and the message.
pub(crate) async fn ask(engine: &Engine, chat_id: &str, tool: &HubTool, arguments: &Value, guard: &CallGuard) -> Asked {
    let request_id = format!("hub-{}", new_id());
    let (title, server) = match &tool.kind {
        HubToolKind::Outside { server, tool } => (format!("{server}: {tool}"), server.clone()),
        _ => ("Run another agent".to_string(), "pitwall".to_string()),
    };
    let (sender, mut answer) = oneshot::channel();
    waiting().insert(
        request_id.clone(),
        Waiter {
            chat_id: chat_id.to_string(),
            hub_name: tool.hub_name.clone(),
            answer: sender,
        },
    );
    let note = notes::hub_approval(
        &request_id,
        &format!("mcp__pitwall__{}", tool.hub_name),
        &title,
        &tool.description,
        arguments,
        &server,
    );
    if let Err(error) = write_note(engine, chat_id, &note).await {
        waiting().remove(&request_id);
        tracing::error!(%error, chat = chat_id, tool = %tool.hub_name, "an engine question could not be asked");
        return Asked::Reply(CallOutcome::Text {
            text: "Pitwall could not ask the owner. The tool did not run.".to_string(),
            is_error: true,
        });
    }
    let wait = engine.inner.waits.hub_approval;
    tokio::select! {
        answered = &mut answer => return outcome_of(answered.ok()),
        _ = tokio::time::sleep(wait) => {
            if waiting().remove(&request_id).is_some() {
                close(engine, chat_id, &request_id, pb::ApprovalOutcome::Expired, pb::ApprovalBy::TimeLimit).await;
                tracing::info!(chat = chat_id, tool = %tool.hub_name, "an engine question expired");
                return Asked::Reply(CallOutcome::Text {
                    text: format!("Nobody answered in {} minutes. The tool did not run.", wait.as_secs() / 60),
                    is_error: true,
                });
            }
        }
        _ = guard.ended() => {
            if waiting().remove(&request_id).is_some() {
                close(engine, chat_id, &request_id, pb::ApprovalOutcome::Cancelled, pb::ApprovalBy::Agent).await;
                return Asked::Ended;
            }
        }
    }
    // The owner's answer took the waiter first: it counts.
    outcome_of(answer.await.ok())
}

fn outcome_of(answered: Option<Answered>) -> Asked {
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
        // The answer failed before it was handed over: the call does not run.
        None => Asked::Ended,
    }
}

/// One note in the journal of the chat, its events, and the chat published.
async fn write_note(engine: &Engine, chat_id: &str, note: &[u8]) -> Result<(), EngineError> {
    let chat = engine.chat(chat_id)?;
    let mut st = chat.state.lock().await;
    engine.record(&chat, &mut st, Source::Engine, note)?;
    engine.publish_chat(&mut st);
    Ok(())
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
/// a `choice_id`: `INVALID_ARGUMENT`.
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
    let hub_name = {
        let waiting = waiting();
        match waiting.get(&answer.request_id) {
            Some(waiter) if waiter.chat_id == answer.chat_id => waiter.hub_name.clone(),
            // Another device was first, or the question is over.
            _ => return Ok(()),
        }
    };
    if outcome == pb::ApprovalOutcome::AllowAlways {
        write_always(engine, &chat.workspace_id, &hub_name).await?;
    }
    let mut st = chat.state.lock().await;
    if !st.pending.iter().any(|pending| pending.request_id == answer.request_id) {
        return Ok(());
    }
    let Some(waiter) = waiting().remove(&answer.request_id) else {
        return Ok(());
    };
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
