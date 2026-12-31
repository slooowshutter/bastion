//! Owner images in Chief (CONTRACTS-30.md 4.2).

mod common;
mod support;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use bastion_core::limits::ATTACHMENT_IMAGE_MAX_BYTES;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::prompt_block::Block;
use bastion_term::registry::Upper;
use common::claude_world::ClaudeWorld;
use common::codex_world::CodexWorld;
use common::engine_world::EngineWorld;

const PNG: &str = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";

async fn pasted_png(w: &EngineWorld) -> pb::UploadAttachment {
    let workspace_id = match w.run(Body::OpenChief(pb::OpenChief {})).await {
        Ok(Outcome::Chief(home)) => home.workspace_id,
        other => panic!("open_chief: {other:?}"),
    };
    let data = STANDARD.decode(PNG).expect("one pixel");
    pb::UploadAttachment {
        workspace_id,
        upload_id: new_id(),
        name: "Pasted image.png".into(),
        media_type: "image/png".into(),
        total_bytes: data.len() as u64,
        offset: 0,
        data,
        last: true,
    }
}

async fn upload(w: &EngineWorld, part: &pb::UploadAttachment) -> pb::UploadStatus {
    match w.run(Body::UploadAttachment(part.clone())).await {
        Ok(Outcome::Upload(status)) => status,
        other => panic!("upload_attachment: {other:?}"),
    }
}

fn prompt(chat_id: &str, path: &str) -> Body {
    Body::SendPrompt(pb::SendPrompt {
        chat_id: chat_id.into(),
        prompt_id: new_id(),
        blocks: vec![pb::PromptBlock {
            block: Some(Block::Attachment(pb::Attachment {
                path: path.into(),
                media_type: "image/png".into(),
            })),
        }],
        steer: false,
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e3010_pasted_image_reaches_chief_as_a_codex_picture_after_restart() {
    let mut c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
    let mut part = pasted_png(&c.w).await;
    let rest = part.data.split_off(4);
    part.last = false;
    let first = upload(&c.w, &part).await;
    assert_eq!(first.received, 4);
    assert!(!first.complete && first.path.is_empty());
    c.w.restart(false).await;
    assert_eq!(upload(&c.w, &part).await, first);
    part.offset = first.received;
    part.data = rest;
    part.last = true;
    let done = upload(&c.w, &part).await;
    assert!(done.complete && done.received == part.total_bytes);
    assert_eq!(upload(&c.w, &part).await, done);
    assert!(done.path.starts_with(".context/attachments/"));

    let chat = match c
        .run(Body::CreateChat(pb::CreateChat {
            workspace_id: part.workspace_id,
            agent: "codex".into(),
            ..Default::default()
        }))
        .await
    {
        Ok(Outcome::Chat(chat)) => chat,
        other => panic!("create_chat: {other:?}"),
    };
    let sent = c.run(prompt(&chat.chat_id, &done.path)).await;
    assert!(matches!(sent, Ok(Outcome::Prompt(_))), "{sent:?}");
    c.turns(&chat.chat_id, 1).await;
    let requests = c.sent_requests(&chat.chat_id, "turn/start");
    let input = &requests[0]["params"]["input"];
    assert_eq!(input[0]["type"], "localImage");
    let file = std::path::Path::new(input[0]["path"].as_str().expect("picture path"));
    assert!(file.starts_with(c.w.top.join("root/state")));
    assert_eq!(STANDARD.encode(tokio::fs::read(file).await.expect("Codex image")), PNG);
    assert_eq!(input[1]["text"], done.path);
    assert!(!c.w.top.join("root/chief/.context").exists());
    c.w.engine.stop_agents().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e3010_chief_gets_the_image_inline_and_other_workspaces_cannot_use_its_path() {
    let c = ClaudeWorld::new().await;
    let mut part = pasted_png(&c.c.w).await;
    part.name = "../../CLAUDE.md".into();
    let done = upload(&c.c.w, &part).await;
    assert_eq!(done.path, format!(".context/attachments/{}/image.png", part.upload_id));
    let ordinary = c.claude_chat().await;
    let error = c.c.run(prompt(&ordinary.chat_id, &done.path)).await.expect_err("another workspace");
    assert_eq!(error.code(), pb::ErrorCode::InvalidArgument);
    let chief = c.claude_chat_in(&part.workspace_id).await;
    let sent = c.c.run(prompt(&chief.chat_id, &done.path)).await;
    assert!(matches!(sent, Ok(Outcome::Prompt(_))), "{sent:?}");
    c.passes(&chief.chat_id, 1).await;
    let picture = &c.prompts()[0]["content"][0];
    assert_eq!(picture["type"], "image");
    assert_eq!(picture["source"]["data"], PNG);
    assert!(!c.c.sent(&chief.chat_id).iter().any(|line| line.to_string().contains(PNG)));
    c.c.w.engine.stop_agents().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e3010_only_the_app_can_complete_a_chief_image() {
    let c = ClaudeWorld::new().await;
    let w = &c.c.w;
    let mut part = pasted_png(w).await;
    let chief = c.claude_chat_in(&part.workspace_id).await;
    let rest = part.data.split_off(16);
    part.last = false;
    let first = upload(w, &part).await;
    let partial = format!(".context/attachments/{}/.part", part.upload_id);
    let error = w.run(prompt(&chief.chat_id, &partial)).await.expect_err("partial file");
    assert_eq!(error.code(), pb::ErrorCode::InvalidArgument);

    part.offset = first.received;
    part.data = rest;
    part.last = true;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::UploadAttachment(part.clone())),
    };
    let result = w.engine.execute_from(command, &support::cli()).await;
    assert!(matches!(result.result, Some(Outcome::Error(error)) if error.message == "Use the app."));

    let mut changed = part.clone();
    changed.media_type = "image/jpeg".into();
    let error = w.run(Body::UploadAttachment(changed)).await.expect_err("changed image type");
    assert_eq!(error.code(), pb::ErrorCode::FailedPrecondition);
    assert!(upload(w, &part).await.complete);

    let mut too_big = pasted_png(w).await;
    too_big.total_bytes = ATTACHMENT_IMAGE_MAX_BYTES + 1;
    too_big.last = false;
    let error = w
        .run(Body::UploadAttachment(too_big))
        .await
        .expect_err("too large to deliver as a picture");
    assert_eq!(error.code(), pb::ErrorCode::InvalidArgument);
    let mut document = pasted_png(w).await;
    document.media_type = "text/plain".into();
    let error = w.run(Body::UploadAttachment(document)).await.expect_err("not an image");
    assert_eq!(error.code(), pb::ErrorCode::FailedPrecondition);
    assert!(!w.top.join("root/chief/.context").exists());
}
