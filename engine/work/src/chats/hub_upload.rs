//! The lead's wiring of two commands of the third version of CONTRACTS-3.md:
//! `upload_attachment` (section 15, card E39 does the files) and `hub_call`
//! (section 16, card E40 does the protocol), with the steps of part 4
//! (CONTRACTS-4.md 5.3).

use std::sync::Arc;

use bastion_agent::hub::{self, CallOutcome, HubContext, HubStep};
use bastion_agent::tools::{self, HubToolKind};
use bastion_core::EngineError;
use bastion_core::limits::{HUB_MESSAGE_MAX_BYTES, PORT_BLOCK};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_term::registry::Caller;

use crate::attachments;
use crate::chats::Chat;
use crate::chats::hub_approval::{self, Asked};
use crate::engine::{Engine, failed, workspace_folder};
use crate::tool_memory::ChatFacts;

impl Engine {
    /// Section 15.1. The workspace must be ready. One part at a time for
    /// the whole engine.
    pub(crate) async fn upload_attachment(&self, part: pb::UploadAttachment) -> Result<pb::UploadStatus, EngineError> {
        let workspace = self.workspace(&part.workspace_id)?;
        if workspace.state != pb::WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        let project = self.project(&workspace.project_id)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        // ponytail: one lock for every upload. A part is at most 512 KiB, so a
        // second upload waits a few milliseconds. Locks by upload if two
        // devices ever send big files at the same time.
        let _one = self.chats().uploads.lock().await;
        attachments::upload(&folder, &part).await
    }

    /// Section 16.2 of CONTRACTS-3.md. Card E420 switched this body to the
    /// steps of part 4 (`hub_call_steps`, CONTRACTS-4.md 5.3): the list of
    /// the chat comes from `ToolMemory`, and `hub::step` reads it.
    pub(crate) async fn hub_call(&self, call: pb::HubCall, caller: &Caller) -> Result<pb::HubReply, EngineError> {
        self.hub_call_steps(call, caller).await
    }

    /// CONTRACTS-4.md 5.3. Real code of P4.0, in this order.
    pub(crate) async fn hub_call_steps(&self, call: pb::HubCall, caller: &Caller) -> Result<pb::HubReply, EngineError> {
        let empty = || pb::HubReply { reply: String::new() };
        // (1) The size check and the context of part 3.
        let (chat, context) = self.hub_context(&call)?;
        let chat = chat.state.lock().await.chat();
        // (2) The tools of the chat, from memory (4.2 rule 8).
        let chat_facts = self.chat_facts(&chat)?;
        let input = self.tool_memory().await?.input_for(&chat_facts);
        // (3) With `send_feedback` beside `workspace_info` (CONTRACTS-10.md
        // section 3), in every chat, and `phone` whenever a phone is registered
        // for Phone Bridge (CONTRACTS-26.md section 6).
        let mut tools = tools::offered_hub_tools(&input);
        tools.insert(tools.len().min(1), hub::send_feedback_tool());
        let phones = self.phone_summaries();
        if !phones.is_empty() {
            tools.push(hub::phone_tool(&phones));
        }
        // (4)
        let (id, tool, arguments) = match hub::step(&call.message, &context, &tools) {
            HubStep::Reply(reply) => {
                return Ok(pb::HubReply {
                    reply: reply.unwrap_or_default(),
                });
            }
            HubStep::Cancel { request_id } => {
                self.inner.hub_calls.cancel(caller.connection, &request_id);
                return Ok(empty());
            }
            HubStep::Call { id, tool, arguments } => (id, tool, arguments),
        };
        // (5) A call whose key was cancelled before does not run.
        let Some(guard) = self.inner.hub_calls.register(caller.connection, &id, &chat.chat_id) else {
            return Ok(empty());
        };
        // (6) The engine question (section 9). In the mode `AUTO` of the
        // chat (CONTRACTS-12.md 9.6), an outside tool in state `ON` runs as
        // one in state `ALWAYS`; the agent of the snapshot of (1).
        let unasked = matches!(tool.kind, HubToolKind::Outside { .. }) && self.runs_unasked(&chat_facts, &chat.agent);
        if tool.asks && !unasked {
            match hub_approval::ask(self, &chat.chat_id, &tool, &arguments, &guard).await {
                // An end that came while the answer was handed over wins: the tool does not run.
                Asked::Run if guard.is_ended() => return Ok(empty()),
                Asked::Run => {}
                Asked::Reply(outcome) => {
                    return Ok(pb::HubReply {
                        reply: hub::call_reply(&id, &outcome),
                    });
                }
                Asked::Ended => return Ok(empty()),
            }
        }
        // (7)
        let outcome = match &tool.kind {
            HubToolKind::Outside { server, tool } => self.call_outside_tool(server, tool, arguments, &guard).await,
            HubToolKind::RunAgent => self.run_agent(&chat, arguments, &guard).await,
            HubToolKind::DeviceRun => self.device_run(&chat, arguments, &guard).await,
            HubToolKind::Phone => self.call_phone(&chat, arguments, &guard).await,
            HubToolKind::SendFeedback => Some(self.send_feedback(&chat, &arguments)),
            // `step` answers `workspace_info` itself.
            HubToolKind::WorkspaceInfo => Some(CallOutcome::Text {
                text: "internal: workspace_info is answered by the hub".to_string(),
                is_error: true,
            }),
        };
        // (8) No outcome: the call ended, and the agent no longer waits.
        Ok(match outcome {
            Some(outcome) => pb::HubReply {
                reply: hub::call_reply(&id, &outcome),
            },
            None => empty(),
        })
    }

    /// The `bastion mcp` connection of `caller` ended (5.3, rule 4 of the
    /// end): every call of it ends.
    pub(crate) fn hub_connection_closed(&self, caller: &Caller) {
        self.inner.hub_calls.end_connection(caller.connection);
    }

    /// The size check of 16.2 and the `HubContext` of the chat (part 3).
    fn hub_context(&self, call: &pb::HubCall) -> Result<(Arc<Chat>, HubContext), EngineError> {
        if call.message.len() > HUB_MESSAGE_MAX_BYTES {
            return Err(EngineError::invalid(format!(
                "a message for the tool hub is at most {HUB_MESSAGE_MAX_BYTES} bytes"
            )));
        }
        let chat = self.chat(&call.chat_id)?;
        let workspace = self.workspace(&chat.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let context = HubContext {
            engine_build: bastion_core::BUILD.to_string(),
            project: project.name.clone(),
            host: rustix::system::uname().nodename().to_string_lossy().into_owned(),
            folder: workspace_folder(self.paths(), &project, &workspace).to_string_lossy().into_owned(),
            branch: workspace.branch.clone(),
            start_ref: workspace.start_ref.clone(),
            port: u16::try_from(workspace.port_base).ok().filter(|port| *port != 0),
            port_block: PORT_BLOCK as u16,
            shared: project.settings.shared_folders.clone(),
        };
        Ok((chat, context))
    }

    /// What `ToolMemory::input_for` needs to know of a chat (21.2), with its
    /// family from the entry of its agent (`Engine::tool_facts`).
    fn chat_facts(&self, chat: &pb::Chat) -> Result<ChatFacts, EngineError> {
        self.tool_facts(&chat.chat_id, &chat.workspace_id, &chat.agent)
    }
}
