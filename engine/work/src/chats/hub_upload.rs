//! The lead's wiring of two commands of the third version of CONTRACTS-3.md:
//! `upload_attachment` (section 15, card E39 does the files) and `hub_call`
//! (section 16, card E40 does the protocol).

use pitwall_agent::hub::{self, HubContext};
use pitwall_core::EngineError;
use pitwall_core::limits::{HUB_MESSAGE_MAX_BYTES, PORT_BLOCK};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;

use crate::attachments;
use crate::engine::{Engine, failed, workspace_folder};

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

    /// Section 16.2.
    pub(crate) async fn hub_call(&self, call: pb::HubCall) -> Result<pb::HubReply, EngineError> {
        if call.message.len() > HUB_MESSAGE_MAX_BYTES {
            return Err(EngineError::invalid(format!(
                "a message for the tool hub is at most {HUB_MESSAGE_MAX_BYTES} bytes"
            )));
        }
        let chat = self.chat(&call.chat_id)?;
        let workspace = self.workspace(&chat.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let context = HubContext {
            engine_build: pitwall_core::BUILD.to_string(),
            project: project.name.clone(),
            host: rustix::system::uname().nodename().to_string_lossy().into_owned(),
            folder: workspace_folder(self.paths(), &project, &workspace).to_string_lossy().into_owned(),
            branch: workspace.branch.clone(),
            start_ref: workspace.start_ref.clone(),
            port: u16::try_from(workspace.port_base).ok().filter(|port| *port != 0),
            port_block: PORT_BLOCK as u16,
            shared: project.settings.shared_folders.clone(),
        };
        Ok(pb::HubReply {
            reply: hub::handle(&call.message, &context).unwrap_or_default(),
        })
    }
}
