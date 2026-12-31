//! The owner's opt-in covers new permissions in the selected agent's turns only.
mod common;
mod support;

use bastion_protocol::pb::{self, ApprovalMode, agent_event::Body as Event, command::Body, command_result::Result as Outcome};
use common::codex_world::{CodexWorld, approvals};
use serde_json::json;
use support::{P4World, PATIENCE, cli, mcp, result_text, tools_call};

fn set(agent: &str, mode: ApprovalMode) -> Body {
    Body::SetApprovalMode(pb::SetApprovalMode {
        agent: agent.into(),
        mode: mode as i32,
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_only_the_app_can_opt_in_a_supported_entry() {
    let w = P4World::new().await;
    let plain = pb::Agent {
        agent_id: "plain".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Plain".into(),
        command: vec!["plain".into()],
        ..Default::default()
    };
    assert!(matches!(
        w.run(Body::UpsertAgent(pb::UpsertAgent { agent: Some(plain) })).await,
        Ok(Outcome::Agent(_))
    ));
    for caller in [cli(), mcp()] {
        assert_eq!(
            w.refused(&caller, set("codex", ApprovalMode::ApproveAll)).await.message,
            "Use the app."
        );
    }
    assert!(w.run(set("plain", ApprovalMode::ApproveAll)).await.is_err());
    let Ok(Outcome::ApprovalModes(list)) = w.run(set("codex", ApprovalMode::ApproveAll)).await else {
        panic!("owner's change refused")
    };
    for name in ["claude", "codex", "opencode", "plain"] {
        let row = list.modes.iter().find(|row| row.agent == name).expect("listed");
        assert_eq!(row.supports_approve_all, name != "plain", "{name}");
        assert_eq!(
            row.mode(),
            if name == "codex" {
                ApprovalMode::ApproveAll
            } else {
                ApprovalMode::Auto
            }
        );
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_agent_permission_is_recorded_before_answering_once() {
    let c = CodexWorld::new("command-approval", &["--hub-ready", "--only-hub"]).await;
    assert!(matches!(
        c.run(set("codex", ApprovalMode::ApproveAll)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let id = c.chat().await.chat_id;
    c.send(&id, "Run it").await;
    let events = c.turns(&id, 1).await;
    assert_eq!(approvals(&events).len(), 1);
    assert!(events.iter().any(|e| matches!(&e.body, Some(Event::ApprovalResolved(r)) if r.by()==pb::ApprovalBy::Agent && r.outcome()==pb::ApprovalOutcome::AllowOnce)));
    let journal = c.journal(&id);
    let note = journal.iter().position(|(_, line)| line["bastion"] == "approval").expect("note");
    let accept = journal
        .iter()
        .position(|(_, line)| line["result"]["decision"] == "accept")
        .expect("answer");
    assert!(note < accept);
    assert_eq!(c.listed(&id).pending_approvals, 0);
    c.w.engine.stop_agents().await;
}

async fn chief_turn(c: &CodexWorld) -> String {
    let Ok(Outcome::Chief(home)) = c.run(Body::OpenChief(pb::OpenChief {})).await else {
        panic!("Chief")
    };
    let create = Body::CreateChat(pb::CreateChat {
        agent: "codex".into(),
        workspace_id: home.workspace_id,
        ..Default::default()
    });
    let Ok(Outcome::Chat(chat)) = c.run(create).await else {
        panic!("thread")
    };
    c.send(&chat.chat_id, "archive the workspace").await;
    c.wait_listed(&chat.chat_id, "a running turn", |row| row.state() == pb::SessionState::Running)
        .await;
    chat.chat_id
}

async fn archive(c: &CodexWorld, id: &str) -> (String, bool) {
    let call = tools_call(json!(1), "archive_workspace", json!({"workspace":c.workspace.workspace_id}));
    match tokio::time::timeout(PATIENCE, c.run(P4World::hub_call(id, &call))).await {
        Ok(Ok(Outcome::HubReply(reply))) => result_text(&serde_json::from_str(&reply.reply).expect("hub JSON")),
        other => panic!("archive: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_chief_can_archive_only_after_opt_in_and_revocation_restores_the_card() {
    let c = CodexWorld::new("text", &[]).await;
    c.set("mode", "no-turn-end");
    assert!(matches!(
        c.run(set("codex", ApprovalMode::ApproveAll)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let first = chief_turn(&c).await;
    assert!(matches!(
        c.run(set("codex", ApprovalMode::Auto)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let deny = async {
        c.wait_listed(&first, "a question", |row| row.pending_approvals == 1).await;
        let asked = approvals(&c.events(&first).await);
        assert_eq!(asked.len(), 1);
        assert!(matches!(
            c.run(set("codex", ApprovalMode::ApproveAll)).await,
            Ok(Outcome::ApprovalModes(_))
        ));
        assert_eq!(c.listed(&first).pending_approvals, 1, "a previous card needs a decision");
        c.answer(&first, &asked[0].request_id, pb::ApprovalOption::Deny).await;
    };
    let (result, ()) = tokio::join!(archive(&c, &first), deny);
    assert_eq!(result, ("The owner denied this tool call.".into(), true));
    assert!(c.folder().is_dir());
    let second = chief_turn(&c).await;
    let (text, failed) = archive(&c, &second).await;
    assert!(!failed, "{text}");
    assert!(approvals(&c.events(&second).await).is_empty());
    assert_eq!(
        c.w.stored_workspace(&c.workspace.workspace_id).state(),
        pb::WorkspaceState::Archived
    );
    assert!(!c.folder().exists());
    for start in c.chat_starts() {
        let args = CodexWorld::argv(&start);
        assert!(
            args.windows(2)
                .any(|p| p == ["-c", r#"mcp_servers.bastion.default_tools_approval_mode="approve""#])
        );
    }
    c.w.engine.stop_agents().await;
}

#[path = "support/record_claude.rs"]
mod record_claude;

#[tokio::test(flavor = "multi_thread")]
async fn e1203_claude_owner_questions_and_disabled_tools_are_never_auto_answered() {
    let w = P4World::new().await;
    assert!(matches!(
        w.run(set("claude", ApprovalMode::ApproveAll)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let workspace = w.workspace("alpha").await;
    w.set_tool(
        &w.organization(),
        &workspace.workspace_id,
        "builtin:claude:Write",
        pb::ToolState::Off,
    )
    .await;
    for name in ["Write", "AskUserQuestion", "ExitPlanMode"] {
        w.claude(&record_claude::RECORD_CLAUDE.replace("\"Write\"", &format!("\"{name}\"")));
        let id = w.chat(&workspace.workspace_id).await.chat_id;
        w.send(&id, "start").await;
        w.wait_state(&id, pb::SessionState::RequiresAction).await;
        assert_eq!(approvals(&w.events(&id).await)[0].tool_name, name);
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_nested_chat_requires_both_agents_to_opt_in() {
    let w = P4World::new().await;
    let workspace = w.workspace("alpha").await;
    w.set_tool(&w.organization(), "", "hub:run_agent", pb::ToolState::Always).await;
    assert!(matches!(
        w.run(set("claude", ApprovalMode::ApproveAll)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let create = Body::CreateChat(pb::CreateChat {
        agent: "codex".into(),
        workspace_id: workspace.workspace_id,
        ..Default::default()
    });
    let Ok(Outcome::Chat(caller)) = w.run(create).await else {
        panic!("caller")
    };
    for (mode, flag) in [
        (ApprovalMode::Auto, "auto"),
        (ApprovalMode::ApproveAll, "bypassPermissions"),
        (ApprovalMode::Ask, "default"),
    ] {
        assert!(matches!(w.run(set("codex", mode)).await, Ok(Outcome::ApprovalModes(_))));
        let call = tools_call(json!(flag), "run_agent", json!({"agent":"claude","task":"say hi"}));
        let reply = tokio::time::timeout(PATIENCE, w.hub(&mcp(), &caller.chat_id, &call))
            .await
            .expect("call ends")
            .expect("a reply");
        assert!(!result_text(&reply).1, "{reply}");
        let args = w.starts().last().expect("a Claude start")["argv"].clone();
        assert!(
            args.as_array()
                .is_some_and(|args| args.windows(2).any(|p| p[0] == "--permission-mode" && p[1] == flag)),
            "{args}"
        );
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_run_agent_needs_no_card_in_a_live_approved_turn() {
    let w = P4World::new().await;
    assert!(matches!(
        w.run(set("claude", ApprovalMode::ApproveAll)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let (_, parent) = w.held_chat("alpha").await;
    let list = Body::ListChatTools(pb::ListChatTools { chat_id: parent.clone() });
    let Ok(Outcome::ChatTools(tools)) = w.run(list).await else {
        panic!("tools")
    };
    let row = tools.tools.iter().find(|row| row.key == "hub:run_agent").expect("run_agent");
    assert!(row.offered && !row.asks);
    assert_eq!(row.state(), pb::ToolState::On);
    w.replay("text", "--loop");
    let call = tools_call(json!(1), "run_agent", json!({"agent":"claude","task":"say hi"}));
    let reply = tokio::time::timeout(PATIENCE, w.hub(&mcp(), &parent, &call))
        .await
        .expect("call ends")
        .expect("a reply");
    assert!(!result_text(&reply).1, "{reply}");
    assert!(approvals(&w.events(&parent).await).is_empty());
    assert_eq!(w.stored(|s| s.parent_chat_ids()).values().filter(|id| **id == parent).count(), 1);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1203_regrant_cannot_authorize_the_old_turn_or_resolve_a_card_twice() {
    let w = P4World::new().await;
    assert!(matches!(
        w.run(set("claude", ApprovalMode::ApproveAll)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let (_, parent) = w.held_chat("alpha").await;
    assert!(matches!(
        w.run(set("claude", ApprovalMode::Auto)).await,
        Ok(Outcome::ApprovalModes(_))
    ));
    let caller = mcp();
    for i in 1..=2 {
        let call = tools_call(json!(i), "run_agent", json!({"agent":"claude","task":"say hi"}));
        let deny = async {
            w.wait_state(&parent, pb::SessionState::RequiresAction).await;
            let asked = approvals(&w.events(&parent).await);
            assert_eq!(asked.len(), i);
            if i == 1 {
                assert!(matches!(
                    w.run(set("claude", ApprovalMode::ApproveAll)).await,
                    Ok(Outcome::ApprovalModes(_))
                ));
            }
            let request_id = &asked[i - 1].request_id;
            let decision = Body::AnswerApproval(pb::AnswerApproval {
                chat_id: parent.clone(),
                request_id: request_id.clone(),
                decision: pb::ApprovalOption::Deny as i32,
                ..Default::default()
            });
            assert!(matches!(w.run(decision.clone()).await, Ok(Outcome::Done(_))));
            assert!(matches!(w.run(decision).await, Ok(Outcome::Done(_))));
            let events = w.events(&parent).await;
            let resolved: Vec<_> = events
                .iter()
                .filter_map(|event| match &event.body {
                    Some(Event::ApprovalResolved(r)) if &r.request_id == request_id => Some((r.outcome(), r.by())),
                    _ => None,
                })
                .collect();
            assert_eq!(resolved, [(pb::ApprovalOutcome::Deny, pb::ApprovalBy::User)]);
        };
        let (response, ()) = tokio::join!(w.hub(&caller, &parent, &call), deny);
        assert!(response.as_ref().is_some_and(|reply| result_text(reply).1));
    }
    assert!(w.stored(|s| s.parent_chat_ids()).is_empty());
    w.stop().await;
}
