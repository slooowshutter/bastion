//! Card E60 (the lead). `list_models` (CONTRACTS-5.md section 11): the
//! models and efforts that a chat can choose, for each kind.

use std::sync::Arc;
use std::time::{Duration, Instant};

use pitwall_agent::acp::wire;
use pitwall_agent::codex::side as codex_side;
use pitwall_agent::decode::AgentKind;
use pitwall_core::EngineError;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;

use super::Chat;
use crate::engine::{Engine, failed};

/// How often `list_models` looks at a start that it waits for.
const LOOK: Duration = Duration::from_millis(50);

impl Engine {
    /// `list_models { chat_id }` (section 2, 11). `NOT_FOUND` for a chat
    /// that is not there; `FAILED_PRECONDITION` for a chat of the kind
    /// `claude`, and when the agent gave no list (the message says why).
    /// Codex: a side process (11.1), or the models of the model provider.
    /// ACP: the newest `configOptions` of the chat, with a process started
    /// for it when there is none (11.2). It runs beside the other commands;
    /// its result is not stored.
    pub(crate) async fn list_models(&self, list: pb::ListModels) -> Result<pb::ModelList, EngineError> {
        let chat = self.chat(&list.chat_id)?;
        let (kind, agent_id, account, model) = {
            let st = chat.state.lock().await;
            (
                st.decoder.kind(),
                st.row.agent.clone(),
                st.row.account.clone(),
                st.row.model.clone(),
            )
        };
        if kind == AgentKind::Claude {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                "A Claude chat has no model list of the agent: the app has its own.",
            ));
        }
        let agent = self
            .store(|s| s.agent(&agent_id))?
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, format!("{}.", super::NO_AGENT)))?;
        match kind {
            AgentKind::Acp => self.acp_models(&chat, &agent).await,
            _ => self.codex_list(&agent, &account, &model).await,
        }
    }

    /// 11.1: the models of the model provider of the entry, or `model/list`
    /// of a side process of the account (kept for `MODEL_LIST_FRESH`), with
    /// the efforts of the model of the chat.
    async fn codex_list(&self, agent: &pb::Agent, account: &str, model: &str) -> Result<pb::ModelList, EngineError> {
        if let Some(provider) = &agent.model_provider {
            return Ok(codex_side::provider_models(provider));
        }
        let (models, cut) = self.codex_models(agent, account).await.map_err(|cause| {
            tracing::warn!(%cause, agent = %agent.agent_id, "the model list of Codex could not be read");
            failed(
                ErrorCode::FailedPrecondition,
                format!(
                    "Pitwall could not read the models of {}. The log of the engine has the cause.",
                    agent.name
                ),
            )
        })?;
        if models.is_empty() {
            return Err(failed(
                ErrorCode::FailedPrecondition,
                format!("{} lists no model for this account.", agent.name),
            ));
        }
        Ok(codex_side::model_list(&models, model, cut))
    }

    /// 11.2: from the newest `configOptions` of the chat. A chat with no
    /// process starts one with steps 1 and 2 of the handshake only, and
    /// this answers after step 2, at most `AGENT_INIT_MAX`; a start that
    /// failed, or that wait over, is `FAILED_PRECONDITION` with the text of
    /// its notice.
    async fn acp_models(&self, chat: &Arc<Chat>, agent: &pb::Agent) -> Result<pb::ModelList, EngineError> {
        let deadline = Instant::now() + self.agent_waits().init_max;
        {
            let mut st = chat.state.lock().await;
            if st.acp.options.is_null() && st.run.is_none() {
                st.acp.models_only = true;
                st.acp.failed = None;
                let started = self.start_process(chat, &mut st).await;
                st.acp.models_only = false;
                if let Err(start) = started {
                    // The notice of the failed start, as `start_head` writes it.
                    self.notice_with(chat, &mut st, pb::NoticeLevel::Error, &start.text, start.action, &start.subject);
                    self.publish_chat(&mut st);
                    return Err(failed(ErrorCode::FailedPrecondition, start.text));
                }
                self.publish_chat(&mut st);
            }
        }
        loop {
            {
                let st = chat.state.lock().await;
                if !st.acp.options.is_null() {
                    let list = wire::config_models(&st.acp.options);
                    if list.models.is_empty() {
                        return Err(failed(ErrorCode::FailedPrecondition, format!("{} lists no model.", agent.name)));
                    }
                    return Ok(list);
                }
                if let Some(text) = &st.acp.failed {
                    return Err(failed(ErrorCode::FailedPrecondition, text.clone()));
                }
                if st.run.is_none() {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        format!("{} stopped before it listed its models.", agent.name),
                    ));
                }
                // The session is up with no `configOptions`: a plain agent
                // can have none, and no later answer brings them.
                if st.acp.session_up() {
                    return Err(failed(ErrorCode::FailedPrecondition, format!("{} lists no model.", agent.name)));
                }
            }
            if Instant::now() >= deadline {
                // The conversation fails the start at the same moment, with this text.
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    format!("{} did not finish its start in time.", agent.name),
                ));
            }
            tokio::time::sleep(LOOK).await;
        }
    }
}
