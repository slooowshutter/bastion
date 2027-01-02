//! Chief must reach Bastion's one-time archive question even when Codex
//! cannot ask an MCP question of its own (CONTRACTS-30.md 5.2).

mod common;

use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome};
use common::codex_world::CodexWorld;

#[tokio::test(flavor = "multi_thread")]
async fn e3003_only_auto_chief_delegates_the_archive_question_to_bastion() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "e1203");
    let home = match c.run(Body::OpenChief(pb::OpenChief {})).await {
        Ok(Outcome::Chief(home)) => home,
        other => panic!("open_chief: {other:?}"),
    };
    let create = Body::CreateChat(pb::CreateChat {
        agent: "codex".into(),
        workspace_id: home.workspace_id,
        ..Default::default()
    });
    let thread = match c.run(create).await {
        Ok(Outcome::Chat(chat)) => chat.chat_id,
        other => panic!("create_chat: {other:?}"),
    };
    let plain = c.chat().await;
    c.send(&plain.chat_id, "one").await;
    c.turns(&plain.chat_id, 1).await;
    c.send(&thread, "one").await;
    c.turns(&thread, 1).await;
    c.wait_listed(&thread, "idle", |chat| chat.state() == pb::SessionState::Idle).await;

    c.ask_mode("codex").await;
    c.send(&thread, "two").await;
    c.turns(&thread, 2).await;
    c.wait_listed(&thread, "idle", |chat| chat.state() == pb::SessionState::Idle).await;
    let auto = Body::SetApprovalMode(pb::SetApprovalMode {
        agent: "codex".into(),
        mode: pb::ApprovalMode::Auto as i32,
    });
    assert!(matches!(c.run(auto).await, Ok(Outcome::ApprovalModes(_))));
    c.send(&thread, "three").await;
    c.turns(&thread, 3).await;
    c.w.engine.stop_agents().await;

    assert_eq!(c.sent_requests(&thread, "thread/start")[0]["params"]["approvalPolicy"], "never");
    let resumed = c.sent_requests(&thread, "thread/resume");
    assert_eq!(resumed[0]["params"]["approvalPolicy"], "on-request");
    assert_eq!(resumed[1]["params"]["approvalPolicy"], "never");
    let starts = c.chat_starts();
    assert_eq!(starts.len(), 4);
    let archive = r#"mcp_servers.bastion.tools.archive_workspace.approval_mode="approve""#;
    for (start, delegated) in starts.iter().zip([false, true, false, true]) {
        let args = CodexWorld::argv(start);
        let overrides: Vec<_> = args.iter().filter(|arg| arg.contains("approval_mode")).collect();
        if delegated {
            assert_eq!(overrides, [archive]);
            assert!(args.windows(2).any(|pair| pair == ["-c", archive]));
        } else {
            assert!(overrides.is_empty(), "{overrides:?}");
        }
    }
}
