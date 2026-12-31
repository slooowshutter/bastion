//! Card E60 (the lead). `list_models` (CONTRACTS-5.md section 11): the
//! models and efforts that a chat, or a new chat of an entry, can choose,
//! for each kind.

use std::sync::Arc;
use std::time::{Duration, Instant};

use bastion_agent::acp::wire;
use bastion_agent::codex::side as codex_side;
use bastion_agent::decode::{AgentKind, capability};
use bastion_core::EngineError;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;

use super::Chat;
use crate::engine::{Engine, failed};

/// How often `list_models` looks at a start that it waits for.
const LOOK: Duration = Duration::from_millis(50);

impl Engine {
    /// `list_models` (section 2, 11). With a `chat_id`: the models of that
    /// chat, `NOT_FOUND` for a chat that is not there. With an empty
    /// `chat_id`: the models of the entry `agent_id` for a chat not started
    /// yet; `INVALID_ARGUMENT` when both are empty, `NOT_FOUND` for an
    /// unknown entry. A kind with the host's own list (Claude) gets it, with
    /// the efforts when the chat has `effort`. Codex: a side process
    /// (11.1), or the models of the model provider. ACP: the newest
    /// `configOptions` of the chat, with a process started for it when
    /// there is none (11.2); an ACP entry with no chat has no list
    /// (`FAILED_PRECONDITION`). When the agent gave no list:
    /// `FAILED_PRECONDITION`, the message says why. It runs beside the
    /// other commands; its result is not stored.
    pub(crate) async fn list_models(&self, list: pb::ListModels) -> Result<pb::ModelList, EngineError> {
        if list.chat_id.is_empty() {
            return self.entry_models(&list.agent_id, "a", "").await;
        }
        let chat = self.chat(&list.chat_id)?;
        let (kind, agent_id, account, model, effort) = {
            let st = chat.state.lock().await;
            (
                st.decoder.kind(),
                st.row.agent.clone(),
                st.row.account.clone(),
                st.row.model.clone(),
                st.capabilities.iter().any(|name| name == capability::EFFORT),
            )
        };
        if let Some(list) = kind.spec().host_models(effort) {
            return Ok(list);
        }
        let agent = self
            .store(|s| s.agent(&agent_id))?
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, format!("{}.", super::NO_AGENT)))?;
        match kind {
            AgentKind::Acp => self.acp_models(&chat, &agent).await,
            _ => self.codex_list(&agent, &account, &model).await,
        }
    }

    /// `list_models { agent_id }`: the list that a new chat of the entry
    /// gets. A proposal can ask for the efforts of a particular model.
    pub(crate) async fn entry_models(&self, agent_id: &str, account: &str, model: &str) -> Result<pb::ModelList, EngineError> {
        if agent_id.is_empty() {
            return Err(EngineError::invalid("list_models names no chat and no agent entry"));
        }
        let agent = self
            .store(|s| s.agent(agent_id))?
            .ok_or_else(|| EngineError::not_found(format!("no agent entry {agent_id}")))?;
        let kind = super::kind_of_entry(&agent).ok_or_else(|| EngineError::not_found(format!("no agent entry {agent_id}")))?;
        let effort = super::first_capabilities(&agent, kind)
            .iter()
            .any(|name| name == capability::EFFORT);
        if let Some(list) = kind.spec().host_models(effort) {
            return Ok(list);
        }
        match kind {
            AgentKind::Acp => Err(failed(
                ErrorCode::FailedPrecondition,
                "An ACP agent lists its models only inside a chat.",
            )),
            _ => self.codex_list(&agent, account, model).await,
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
                    "Bastion could not read the models of {}. The log of the engine has the cause.",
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
    /// process starts one with steps 1 and 2 of the handshake only, beside
    /// the lock as every start of ACP (`begin_start` with
    /// `AcpState::models_only`; E61 round 2, item 4), so `stop_chat`,
    /// `send_prompt` and the snapshot of the host never wait for its side
    /// commands; this looks at the state of the chat, and answers after
    /// step 2, at most `AGENT_INIT_MAX`. A start that failed, or that wait
    /// over, is `FAILED_PRECONDITION` with the text of its notice; a start
    /// or a process that a stop ended first, with "<name> was stopped
    /// before it listed its models." (item 10).
    async fn acp_models(&self, chat: &Arc<Chat>, agent: &pb::Agent) -> Result<pb::ModelList, EngineError> {
        let deadline = Instant::now() + self.agent_waits().init_max;
        {
            let mut st = chat.state.lock().await;
            if st.acp.options.is_null() && st.run.is_none() && !self.start_runs(chat, &st) {
                st.acp.models_only = true;
                self.begin_start(chat, &mut st);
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
                if st.run.is_none() && !self.start_runs(chat, &st) {
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        format!("{} was stopped before it listed its models.", agent.name),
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
