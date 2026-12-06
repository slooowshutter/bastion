//! Card E414 (lead). The hub tool `run_agent` (CONTRACTS-4.md section 13):
//! another agent of Bastion in the same workspace on one task, as a nested
//! chat, and its last answer as the result.
//!
//! One level only (a nested chat gets "A nested chat cannot start another
//! agent."), one nested run at a time for a workspace (the lock
//! `run_locks` of the engine, given back on every path), a wait of at most
//! `RUN_AGENT_MAX` (from `Waits`) for the end of the first turn of the
//! nested chat, counted from the answer of the question.

use std::sync::Arc;

use bastion_agent::Source;
use bastion_agent::hub::CallOutcome;
use bastion_agent::notes;
use bastion_core::EngineError;
use bastion_core::limits::{PROMPT_TEXT_MAX_BYTES, RUN_AGENT_RESULT_MAX_BYTES};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::prompt_block::Block;
use serde_json::Value;
use tokio::sync::broadcast;

use super::read::{Origin, read_stored};
use super::{Chat, not_a_model, title_of};
use crate::chats::hub_calls::CallGuard;
use crate::engine::Engine;
use crate::tool_memory::ChatFacts;

/// The lock of one workspace for a nested run (13.2 rule 4). Dropping it
/// gives the workspace back, also when the task panics.
struct RunLock<'a> {
    engine: &'a Engine,
    workspace_id: String,
}

impl<'a> RunLock<'a> {
    /// `None`: another run holds the workspace.
    fn take(engine: &'a Engine, workspace_id: &str) -> Option<RunLock<'a>> {
        let mut locks = crate::helpers::lock(&engine.inner.run_locks);
        locks.insert(workspace_id.to_string()).then(|| RunLock {
            engine,
            workspace_id: workspace_id.to_string(),
        })
    }
}

impl Drop for RunLock<'_> {
    fn drop(&mut self) {
        let mut locks = crate::helpers::lock(&self.engine.inner.run_locks);
        locks.remove(&self.workspace_id);
    }
}

/// How the first turn of a nested chat ended.
enum FirstTurn {
    Completed {
        text: String,
        cut: bool,
    },
    /// The status name and the error or notice text.
    Other {
        status: String,
        detail: String,
    },
}

fn error(text: impl Into<String>) -> Option<CallOutcome> {
    Some(CallOutcome::Text {
        text: text.into(),
        is_error: true,
    })
}

/// `TURN_STATUS_FAILED` → `failed`.
fn status_name(status: pb::TurnStatus) -> String {
    status.as_str_name().trim_start_matches("TURN_STATUS_").to_lowercase()
}

/// The result of a completed turn (13.2 rule 9).
fn completed_text(text: &str, cut: bool, title: &str) -> String {
    let mut out = bastion_core::text::head(text, RUN_AGENT_RESULT_MAX_BYTES).to_string();
    if cut || out.len() < text.len() {
        out.push_str("\n[cut by Bastion]");
    }
    out.push_str(&format!("\n(chat: {title})"));
    out
}

/// The first turn of the stored events of a journal, once it ended. A
/// notice before the turn (the warning of 12.3 at each start) is not its detail.
fn first_turn_of(dir: &std::path::Path, origin: Origin, last: u64) -> Result<Option<FirstTurn>, EngineError> {
    let (mut text, mut cut, mut notice, mut ended) = (String::new(), false, String::new(), None);
    let mut started = false;
    read_stored(dir, origin, last, |event| {
        match event.body {
            Some(EventBody::TurnStarted(_)) => started = true,
            Some(EventBody::ItemCompleted(done)) => {
                if let Some(item) = done.item.filter(|item| item.kind() == pb::ItemKind::AssistantText) {
                    text = item.text;
                    cut = item.text_cut;
                }
            }
            Some(EventBody::Notice(found)) if started && found.level() != pb::NoticeLevel::Info => notice = found.text,
            Some(EventBody::TurnCompleted(done)) => {
                ended = Some(done);
                return false;
            }
            _ => {}
        }
        true
    })?;
    Ok(ended.map(|done| match done.status() {
        pb::TurnStatus::Completed => FirstTurn::Completed { text, cut },
        status => FirstTurn::Other {
            status: status_name(status),
            detail: if done.error_message.is_empty() {
                notice
            } else {
                done.error_message
            },
        },
    }))
}

/// True when the call ended already; it does not wait.
async fn call_ended(guard: &CallGuard) -> bool {
    tokio::select! {
        biased;
        () = guard.ended() => true,
        () = std::future::ready(()) => false,
    }
}

impl Engine {
    /// Runs one call of `run_agent` of `chat` (13.2 rules 2 to 10). `None`:
    /// the call ended by one of the ways of 5.3 (the nested chat is
    /// interrupted, and no reply is written).
    pub(crate) async fn run_agent(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        // 2. One level.
        if !chat.parent_chat_id.is_empty() {
            return error("A nested chat cannot start another agent.");
        }
        // 3. The agent, the task and the model.
        let text = |key: &str| arguments.get(key).and_then(Value::as_str).unwrap_or_default();
        let (agent, task, model) = (text("agent"), text("task"), text("model"));
        let agents = self.registry_agents(chat).await;
        if !agents.iter().any(|id| id == agent) {
            return error(format!("No agent {agent}. Agents: {}.", agents.join(", ")));
        }
        if task.is_empty() || task.len() > PROMPT_TEXT_MAX_BYTES {
            return error(format!("The task must be 1 to {PROMPT_TEXT_MAX_BYTES} bytes."));
        }
        if !bastion_agent::tools::is_model_name(model) {
            return error(not_a_model(model));
        }
        // 4. One run at a time for a workspace.
        let Some(_lock) = RunLock::take(self, &chat.workspace_id) else {
            return error("Another agent runs in this workspace now. Try again when it ends.");
        };
        // An end that came already makes no nested chat.
        if call_ended(guard).await {
            return None;
        }
        // 5. The nested chat.
        let blocks = vec![pb::PromptBlock {
            block: Some(Block::Text(task.to_string())),
        }];
        let title = title_of(&blocks);
        let create = pb::CreateChat {
            workspace_id: chat.workspace_id.clone(),
            account: String::new(),
            model: model.to_string(),
            effort: String::new(),
            agent: agent.to_string(),
        };
        let nested = match self.create_chat_in(create, &chat.chat_id, title.clone()).await {
            Ok(nested) => nested,
            Err(failed) if failed.code == ErrorCode::LimitExceeded => return error("This workspace has too many chats."),
            Err(failed) => {
                tracing::error!(error = %failed, chat = %chat.chat_id, "run_agent: the nested chat was not made");
                return error(format!("The agent's turn ended: failed. {}", failed.message));
            }
        };
        let nested_chat = match self.chat(&nested.chat_id) {
            Ok(nested_chat) => nested_chat,
            Err(failed) => return error(format!("The agent's turn ended: failed. {}", failed.message)),
        };
        // 6. The note in the calling chat, then the prompt.
        if let Err(failed) = self.note_nested_run(&chat.chat_id, &nested.chat_id, agent, model, &title).await {
            tracing::error!(error = %failed, chat = %chat.chat_id, "run_agent: the note nested_run was not written");
        }
        let mut events = nested_chat.events.subscribe();
        let send = pb::SendPrompt {
            steer: false,
            chat_id: nested.chat_id.clone(),
            prompt_id: new_id(),
            blocks,
        };
        if let Err(failed) = self.send_prompt_as(send, crate::chief::home::AUTHOR_AGENT).await {
            return error(format!("The agent's turn ended: failed. {}", failed.message));
        }
        // 7 and 8. The wait for the first turn, or its end.
        let wait = self.inner.waits.run_agent;
        let ended = tokio::select! {
            // The end of the call first: nothing more runs after it.
            biased;
            () = guard.ended() => {
                self.interrupt_nested(&nested.chat_id).await;
                return None;
            }
            ended = self.first_turn(&nested_chat, &mut events) => ended,
            () = tokio::time::sleep(wait) => {
                self.interrupt_nested(&nested.chat_id).await;
                return error(format!(
                    "The agent did not end in {} minutes. It was stopped. Its chat stays.",
                    wait.as_secs().div_ceil(60)
                ));
            }
        };
        // 9. The result. A turn that did not complete leaves nothing behind
        // that runs after the lock is given back (13.2 rule 4): no prompt in
        // the queue, no prompt again after a limit.
        match ended {
            Ok(FirstTurn::Completed { text, cut }) => Some(CallOutcome::Text {
                text: completed_text(&text, cut, &title),
                is_error: false,
            }),
            Ok(FirstTurn::Other { status, detail }) => {
                self.interrupt_nested(&nested.chat_id).await;
                error(format!("The agent's turn ended: {status}. {detail}"))
            }
            Err(failed) => {
                tracing::error!(error = %failed, chat = %nested.chat_id, "run_agent: the first turn could not be read");
                self.interrupt_nested(&nested.chat_id).await;
                error(format!("The agent's turn ended: failed. {}", failed.message))
            }
        }
    }

    /// The IDs of the agents of the registry (CONTRACTS-5.md section 3).
    async fn registry_agents(&self, chat: &pb::Chat) -> Vec<String> {
        let facts = ChatFacts {
            chat_id: chat.chat_id.clone(),
            organization_id: String::new(),
            workspace_id: chat.workspace_id.clone(),
            family: None,
            nested: false,
        };
        match self.tool_memory().await {
            Ok(memory) => memory.input_for(&facts).agents.into_iter().map(|(id, _)| id).collect(),
            Err(failed) => {
                tracing::error!(error = %failed, "run_agent: the agents are not known");
                Vec::new()
            }
        }
    }

    /// The note `nested_run` in the journal of the calling chat (13.2 rule 6).
    async fn note_nested_run(&self, parent: &str, nested: &str, agent: &str, model: &str, title: &str) -> Result<(), EngineError> {
        let chat = self.chat(parent)?;
        let mut st = chat.state.lock().await;
        self.record(&chat, &mut st, Source::Engine, &notes::nested_run(nested, agent, model, title))?;
        self.publish_chat(&mut st);
        Ok(())
    }

    /// The nested chat is interrupted, with its queue (13.2 rule 8).
    async fn interrupt_nested(&self, chat_id: &str) {
        let interrupt = pb::InterruptChat {
            chat_id: chat_id.to_string(),
            cancel_queued: true,
        };
        if let Err(failed) = self.interrupt_chat(interrupt).await {
            tracing::error!(error = %failed, chat = %chat_id, "run_agent: the nested chat could not be interrupted");
        }
    }

    /// Waits for the end of the first turn of a nested chat. The stream is
    /// only the signal: the turn is read from the stored events, so an
    /// event lost by a slow reader changes nothing. An error notice before
    /// any turn is a start that failed.
    async fn first_turn(&self, chat: &Arc<Chat>, events: &mut broadcast::Receiver<pb::AgentEvent>) -> Result<FirstTurn, EngineError> {
        let mut started = false;
        loop {
            match events.recv().await {
                Ok(event) => match event.body {
                    Some(EventBody::TurnStarted(_)) => started = true,
                    Some(EventBody::Notice(notice)) if !started && notice.level() == pb::NoticeLevel::Error => {
                        return Ok(FirstTurn::Other {
                            status: "failed".to_string(),
                            detail: notice.text,
                        });
                    }
                    Some(EventBody::TurnCompleted(_)) => {}
                    _ => continue,
                },
                Err(broadcast::error::RecvError::Lagged(_)) => {}
                Err(broadcast::error::RecvError::Closed) => {
                    return Err(EngineError::internal("the nested chat", "its events ended"));
                }
            }
            if let Some(ended) = self.read_first_turn(chat).await? {
                return Ok(ended);
            }
        }
    }

    async fn read_first_turn(&self, chat: &Arc<Chat>) -> Result<Option<FirstTurn>, EngineError> {
        let (kind, last) = {
            let st = chat.state.lock().await;
            (st.decoder.kind(), st.row.last_seq)
        };
        let dir = chat.dir.clone();
        tokio::task::spawn_blocking(move || {
            // The journal is read from its start: the first turn is near it.
            first_turn_of(&dir, Origin::start(kind), last)
        })
        .await
        .map_err(|failed| EngineError::internal("reading a nested chat", failed))?
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e414_the_result_is_cut_at_a_character_border() {
        let text = "é".repeat(RUN_AGENT_RESULT_MAX_BYTES);
        let out = completed_text(&text, false, "t");
        let kept = out.strip_suffix("\n[cut by Bastion]\n(chat: t)").expect("the cut line");
        assert!(kept.len() <= RUN_AGENT_RESULT_MAX_BYTES && kept.chars().all(|c| c == 'é'));
        // A text that the decoder cut is said to be cut too.
        assert_eq!(completed_text("short", true, "t"), "short\n[cut by Bastion]\n(chat: t)");
        assert_eq!(status_name(pb::TurnStatus::Interrupted), "interrupted");
    }
}

#[cfg(test)]
mod registry_tests {
    use std::sync::{Arc, Mutex};

    use super::*;

    /// Item 2 of brief "agents-engine": `run_agent` takes every entry of the
    /// registry, Codex too, and follows its changes. The old list held
    /// `claude` only.
    #[tokio::test(flavor = "multi_thread")]
    async fn fix_agents_engine_run_agent_takes_every_entry_of_the_registry() {
        let dir = tempfile::Builder::new().prefix("pwae3").tempdir_in("/tmp").expect("temp dir");
        let paths = bastion_core::Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(dir.path().join("root/state")).expect("state");
        let store: bastion_store::SharedStore = Arc::new(Mutex::new(bastion_store::Store::open(&paths.store(), 1_000).expect("store")));
        let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = bastion_term::registry::Registry::load(options).await.expect("the registry");
        let engine = Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry,
            tools: Err(EngineError::not_found("no tools in this test")),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        let chat = pb::Chat {
            chat_id: new_id(),
            workspace_id: new_id(),
            ..Default::default()
        };
        assert_eq!(engine.registry_agents(&chat).await, ["claude", "codex", "opencode", "antigravity"]);
        let entry = pb::Agent {
            agent_id: "codex-work".into(),
            kind: pb::AgentKind::Codex as i32,
            name: "Codex at work".into(),
            command: vec!["codex".into()],
            ..Default::default()
        };
        engine.upsert_agent(pb::UpsertAgent { agent: Some(entry) }).await.expect("added");
        assert!(engine.registry_agents(&chat).await.iter().any(|id| id == "codex-work"));
        engine
            .remove_agent(pb::RemoveAgent {
                agent_id: "codex-work".into(),
            })
            .await
            .expect("removed");
        assert_eq!(engine.registry_agents(&chat).await, ["claude", "codex", "opencode", "antigravity"]);

        // The check of wave 2: changes at once, also while the memory of the
        // tools loads, all land, and the list is the registry's.
        let fresh = engine.clone();
        let upserts: Vec<_> = (0..16)
            .map(|n| {
                let engine = fresh.clone();
                tokio::spawn(async move {
                    let entry = pb::Agent {
                        agent_id: format!("codex-{n}"),
                        kind: pb::AgentKind::Codex as i32,
                        name: format!("Codex {n}"),
                        command: vec!["codex".into()],
                        ..Default::default()
                    };
                    engine.upsert_agent(pb::UpsertAgent { agent: Some(entry) }).await.expect("added");
                })
            })
            .collect();
        for upsert in upserts {
            upsert.await.expect("the task");
        }
        let stored: Vec<String> = engine
            .store(|s| s.agents())
            .expect("read")
            .into_iter()
            .map(|agent| agent.agent_id)
            .collect();
        assert_eq!(stored.len(), 20);
        assert_eq!(engine.registry_agents(&chat).await, stored);
        engine.stop_agents().await;
    }
}
