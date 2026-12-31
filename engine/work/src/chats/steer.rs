//! Card E318. Steering: an accepted prompt goes into the turn that runs,
//! and the agent reads it at its next step (CONTRACTS-3.md section 18).
//!
//! Claude gets the user line of 6.3 at once. Codex gets `turn/steer`, and
//! the prompt stays in the queue until the answer (`codex.rs`). Either may
//! read the prompt after the `result` of the turn, in a turn of its own: the
//! queue waits until it cannot (18.6, `State::steer_holds`).

use std::collections::HashMap;
use std::sync::Arc;

use bastion_agent::decode::{AgentKind, capability};
use bastion_agent::journal::Source;
use bastion_agent::notes;
use bastion_core::EngineError;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use serde_json::Value;

use super::{Chat, Picture, State, failed, pictures_of, read_picture, user_frame};
use crate::engine::Engine;

/// 18.4 rule 2: 18.3 does not hold.
const NO_TURN: &str = "No turn runs that can take it: it waits in the queue.";

/// 18.4 rules 2 and 4: a Codex steer of the prompt waits for its answer.
pub(super) const IN_FLIGHT: &str = "This prompt is being given to the agent.";

impl State {
    /// 18.3: a prompt can be steered now.
    pub(super) fn can_steer(&self) -> bool {
        let kind = self.decoder.kind();
        kind.spec().steer
            && self.turn.as_ref().is_some_and(|turn| !turn.interrupted)
            && self.process.is_some()
            && self.run.as_ref().is_some_and(|run| run.ready && run.reason.is_none())
            && (kind != AgentKind::Codex || self.codex.turn_known())
    }

    /// 18.6: the agent of the live process may still read a steered
    /// prompt, so the head of the queue waits.
    pub(super) fn steer_holds(&self) -> bool {
        self.process.is_some() && (self.run.as_ref().is_some_and(|run| run.holds) || self.codex.steering())
    }

    /// The state of a prompt after a steer: `DELIVERED` in the open turn
    /// once it left the queue, else `ACCEPTED` (18.4 rule 1).
    fn status_of(&self, prompt_id: &str) -> pb::PromptStatus {
        let delivered = !self.queue.iter().any(|queued| queued.row.prompt_id == prompt_id);
        let (state, turn_id) = match (delivered, &self.turn) {
            (true, Some(turn)) => (pb::PromptState::Delivered, turn.turn_id.clone()),
            (true, None) => (pb::PromptState::Delivered, String::new()),
            (false, _) => (pb::PromptState::Accepted, String::new()),
        };
        pb::PromptStatus {
            prompt_id: prompt_id.to_string(),
            state: state as i32,
            turn_id,
        }
    }
}

/// 18.3: every chat of a kind that steers has `steer`, also one stored
/// before it, whatever its handshake gave. True when `capabilities` changed.
pub(super) fn add_kind_capabilities(kind: AgentKind, capabilities: &mut Vec<String>) -> bool {
    let missing = kind.spec().steer && !capabilities.iter().any(|name| name == capability::STEER);
    if missing {
        capabilities.push(capability::STEER.to_string());
    }
    missing
}

/// The state of a `system` `session_state_changed` frame of Claude
/// (`running`, `idle`, `requires_action`). `None` for any other frame.
fn session_state(frame: Option<&Value>) -> Option<&str> {
    let frame = frame?;
    (frame.get("type")?.as_str()? == "system" && frame.get("subtype")?.as_str()? == "session_state_changed")
        .then(|| frame.get("state").and_then(Value::as_str))
        .flatten()
}

impl Engine {
    /// The pictures of a prompt, read and encoded with no lock of the chat
    /// held (6.3), by their paths. A picture above the limit, or one that
    /// cannot be read, is left out: the agent gets its path.
    pub(super) async fn read_pictures(&self, chat: &Chat, paths: Vec<String>) -> HashMap<String, Picture> {
        let mut pictures = HashMap::new();
        if paths.is_empty() {
            return pictures;
        }
        let folder = self.workspace(&chat.workspace_id).and_then(|workspace| {
            Ok(super::attachment_root(
                self.paths(),
                &self.project(&workspace.project_id)?,
                &workspace,
            ))
        });
        let folder = match folder {
            Ok(folder) => folder,
            Err(error) => {
                tracing::warn!(%error, chat = %chat.chat_id, "the folder of the pictures of a prompt");
                return pictures;
            }
        };
        for path in paths {
            match read_picture(&folder, &path).await {
                Ok(Some(picture)) => {
                    pictures.insert(path, picture);
                }
                Ok(None) => tracing::info!(%path, "an attached picture is above the limit: the agent gets its path"),
                // The agent still gets the path, and says what it finds there.
                Err(error) => tracing::warn!(%error, %path, "an attached picture could not be read"),
            }
        }
        pictures
    }

    /// Steers the accepted prompt `prompt_id` of the queue into the turn
    /// that runs (18.5). The caller checked `can_steer`. Claude: the note,
    /// the row, then the user line. Codex: `turn/steer`, and the prompt
    /// stays in the queue until the answer.
    pub(super) async fn steer(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        prompt_id: &str,
        pictures: &HashMap<String, Picture>,
    ) -> Result<(), EngineError> {
        let row = st
            .queue
            .iter()
            .find(|queued| queued.row.prompt_id == prompt_id)
            .map(|queued| queued.row.clone())
            .ok_or_else(|| EngineError::not_found(format!("no prompt {prompt_id} in the queue")))?;
        let blocks = tokio::task::block_in_place(|| self.prompt_blocks(chat, &row))?;
        if st.decoder.kind() == AgentKind::Codex {
            return self.codex_steer(chat, st, prompt_id, &blocks).await;
        }
        self.steered(chat, st, prompt_id, &blocks)?;
        // Only a process that says when it is idle can hold the queue:
        // with one that does not, the queue goes on at the `result`.
        if let Some(run) = st.run.as_mut() {
            run.holds = run.states;
        }
        let (line, journaled) = user_frame(&blocks, pictures);
        self.send_line(chat, st, &line, journaled.as_deref()).await
    }

    /// The note `steer`, the row `DELIVERED`, and out of the queue (18.5
    /// rules 1 to 3).
    pub(super) fn steered(&self, chat: &Chat, st: &mut State, prompt_id: &str, blocks: &[pb::PromptBlock]) -> Result<(), EngineError> {
        let turn_id = st.turn.as_ref().map(|turn| turn.turn_id.clone()).unwrap_or_default();
        // Part 30 (CONTRACTS-30.md 2.1): the author that its row keeps.
        let author = st
            .queue
            .iter()
            .find(|queued| queued.row.prompt_id == prompt_id)
            .map(|queued| queued.row.author.clone())
            .unwrap_or_default();
        self.record(chat, st, Source::Engine, &notes::steer(&turn_id, prompt_id, blocks, &author))?;
        self.store(|s| s.set_chat_prompt_state(&chat.chat_id, prompt_id, pb::PromptState::Delivered))?;
        st.queue.retain(|queued| queued.row.prompt_id != prompt_id);
        Ok(())
    }

    /// `send_prompt` with `steer` (18.4 rule 1), right after the prompt was
    /// accepted, and `steer_prompt` after its checks: steered when it can
    /// be, else it waits in the queue. A line that cannot be written is no
    /// error of the command, as for a turn (6.4): the chat says so, and the
    /// cause goes to the log. The answer of the command.
    pub(super) async fn steer_sent(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        prompt_id: &str,
        pictures: &HashMap<String, Picture>,
    ) -> pb::PromptStatus {
        if st.can_steer()
            && let Err(error) = self.steer(chat, st, prompt_id, pictures).await
        {
            tracing::error!(%error, chat = %chat.chat_id, "a prompt could not be steered into the turn that runs");
            self.notice_with(
                chat,
                st,
                pb::NoticeLevel::Error,
                "The prompt could not be given to the agent. The log of the engine has the cause.",
                "retry",
                "",
            );
        }
        st.status_of(prompt_id)
    }

    /// `steer_prompt` (18.4 rule 2): steers an accepted prompt of the
    /// queue. The pictures are read with no lock held (6.3), so every check
    /// is made again once the lock is taken back.
    pub(crate) async fn steer_prompt(&self, steer: pb::SteerPrompt) -> Result<pb::PromptStatus, EngineError> {
        let chat = self.chat(&steer.chat_id)?;
        let (blocks, kind) = {
            let st = chat.state.lock().await;
            let row = self.steer_check(&chat, &st, &steer.prompt_id)?;
            (tokio::task::block_in_place(|| self.prompt_blocks(&chat, &row))?, st.decoder.kind())
        };
        // Codex takes a picture as its path: its bytes are not read (5.3).
        let pictures = match kind {
            AgentKind::Codex => HashMap::new(),
            _ => self.read_pictures(&chat, pictures_of(&blocks)).await,
        };
        let mut st = chat.state.lock().await;
        self.steer_check(&chat, &st, &steer.prompt_id)?;
        let status = self.steer_sent(&chat, &mut st, &steer.prompt_id, &pictures).await;
        self.publish_chat(&mut st);
        Ok(status)
    }

    /// The errors of `steer_prompt` (18.4 rule 2). The row of the prompt
    /// when it can be steered now.
    fn steer_check(&self, chat: &Chat, st: &State, prompt_id: &str) -> Result<super::ChatPromptRow, EngineError> {
        let row = self
            .store(|s| s.chat_prompt(&chat.chat_id, prompt_id))?
            .ok_or_else(|| EngineError::not_found(format!("no prompt {prompt_id}")))?;
        match row.state {
            pb::PromptState::Delivered => return Err(failed(ErrorCode::FailedPrecondition, "This prompt was given to the agent.")),
            pb::PromptState::Cancelled => return Err(failed(ErrorCode::FailedPrecondition, "This prompt was cancelled.")),
            _ => {}
        }
        if st.codex.in_flight(prompt_id) {
            return Err(failed(ErrorCode::FailedPrecondition, IN_FLIGHT));
        }
        if !st.decoder.kind().spec().steer {
            let name = self
                .store(|s| s.agent(&st.row.agent))?
                .map(|agent| agent.name)
                .filter(|name| !name.is_empty())
                .unwrap_or_else(|| "This agent".to_string());
            return Err(failed(
                ErrorCode::FailedPrecondition,
                format!("{name} takes no message while it works."),
            ));
        }
        let queued = st.queue.iter().find(|queued| queued.row.prompt_id == prompt_id);
        match queued {
            Some(queued) if st.can_steer() => Ok(queued.row.clone()),
            _ => Err(failed(ErrorCode::FailedPrecondition, NO_TURN)),
        }
    }

    /// A `system` `session_state_changed` frame of Claude (18.6 rule 1):
    /// the process says when it is idle, and at `idle` it holds no steered
    /// prompt any more, so what waited for it goes on.
    pub(super) async fn claude_session_state(&self, chat: &Arc<Chat>, st: &mut State, frame: Option<&Value>) {
        let Some(state) = session_state(frame) else { return };
        let Some(run) = st.run.as_mut() else { return };
        run.states = true;
        if state == "idle" && std::mem::take(&mut run.holds) {
            self.steer_released(chat, st).await;
        }
    }

    /// The live process holds no steered prompt any more (18.6): what the
    /// end of a turn put off is done now, or, with none, the head of the
    /// queue starts when no turn runs.
    pub(super) async fn steer_released(&self, chat: &Arc<Chat>, st: &mut State) {
        if st.steer_holds() {
            return;
        }
        match st.run.as_mut().and_then(|run| run.after.take()) {
            // The turn ended before: Chief's cards heard of it then.
            Some(after) => {
                self.queue_after_turn(chat, st, after).await;
            }
            None => self.start_head(chat, st, false).await,
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn e318_session_state_reads_only_that_frame() {
        let idle = json!({"type": "system", "subtype": "session_state_changed", "state": "idle"});
        assert_eq!(session_state(Some(&idle)), Some("idle"));
        let status = json!({"type": "system", "subtype": "status", "state": "idle"});
        assert_eq!(session_state(Some(&status)), None);
        let other = json!({"type": "result", "subtype": "session_state_changed", "state": "idle"});
        assert_eq!(session_state(Some(&other)), None);
        assert_eq!(session_state(None), None);
        let no_state = json!({"type": "system", "subtype": "session_state_changed"});
        assert_eq!(session_state(Some(&no_state)), None);
    }

    #[test]
    fn e318_a_kind_that_steers_gets_steer_once() {
        let mut claude = vec!["images".to_string()];
        assert!(add_kind_capabilities(AgentKind::Claude, &mut claude));
        assert_eq!(claude, ["images", "steer"]);
        assert!(!add_kind_capabilities(AgentKind::Claude, &mut claude), "already there");
        let mut codex = Vec::new();
        assert!(add_kind_capabilities(AgentKind::Codex, &mut codex));
        assert_eq!(codex, ["steer"]);
        let mut acp = vec!["model_list".to_string()];
        assert!(!add_kind_capabilities(AgentKind::Acp, &mut acp));
        assert_eq!(acp, ["model_list"]);
    }
}
