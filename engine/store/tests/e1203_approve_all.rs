use bastion_protocol::pb::{Agent, AgentKind, ApprovalMode};
use bastion_store::Store;

#[test]
fn e1203_approve_all_survives_reopen_but_not_revocation_or_agent_replacement() -> Result<(), Box<dyn std::error::Error>> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("store.sqlite");
    let agent = Agent {
        agent_id: "custom".into(),
        name: "Custom".into(),
        command: vec!["codex".into()],
        kind: AgentKind::Codex as i32,
        ..Default::default()
    };
    {
        let s = Store::open(&path, 1000)?;
        s.upsert_agent(&agent, 1001)?;
        s.set_approval_mode("custom", ApprovalMode::Ask, 1002)?;
        for _ in 0..2 {
            s.set_approval_mode("custom", ApprovalMode::ApproveAll, 1003)?;
        }
    }
    let s = Store::open(&path, 1004)?;
    assert_eq!(s.approval_mode("custom")?, ApprovalMode::ApproveAll);
    assert_eq!(s.approval_modes()?["custom"], ApprovalMode::ApproveAll);
    assert_eq!(s.approval_mode("codex")?, ApprovalMode::Auto);
    s.set_approval_mode("custom", ApprovalMode::Auto, 1005)?;
    assert_eq!(s.approval_mode("custom")?, ApprovalMode::Auto);
    s.set_approval_mode("custom", ApprovalMode::ApproveAll, 1006)?;
    s.upsert_agent(
        &Agent {
            command: vec!["another".into()],
            ..agent.clone()
        },
        1007,
    )?;
    assert_eq!(s.approval_mode("custom")?, ApprovalMode::Auto);
    s.set_approval_mode("custom", ApprovalMode::ApproveAll, 1008)?;
    s.remove_agent("custom")?;
    s.upsert_agent(&agent, 1009)?;
    assert_eq!(s.approval_mode("custom")?, ApprovalMode::Auto);
    s.set_approval_mode("custom", ApprovalMode::ApproveAll, 1010)?;
    s.set_approval_mode("custom", ApprovalMode::Ask, 1011)?;
    drop(s);
    assert_eq!(Store::open(&path, 1012)?.approval_mode("custom")?, ApprovalMode::Ask);
    Ok(())
}

#[test]
fn e1203_a_legacy_host_can_revoke_approve_all() -> Result<(), Box<dyn std::error::Error>> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("store.sqlite");
    let store = Store::open(&path, 1000)?;
    store.add_built_in_agents(1000)?;
    store.set_approval_mode("codex", ApprovalMode::ApproveAll, 1001)?;
    drop(store);
    let old = rusqlite::Connection::open(&path)?;
    old.execute(
        "INSERT INTO agent_approval_mode (agent,mode,changed_ms) VALUES ('codex','ask',1002)",
        [],
    )?;
    drop(old);
    let reopened = Store::open(&path, 1003)?;
    assert_eq!(reopened.approval_mode("codex")?, ApprovalMode::Ask);
    assert_eq!(reopened.approval_modes()?["codex"], ApprovalMode::Ask);
    Ok(())
}

#[test]
fn e1203_legacy_edit_in_place_cannot_transfer_consent() -> Result<(), Box<dyn std::error::Error>> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("store.sqlite");
    let store = Store::open(&path, 1000)?;
    let agent = Agent {
        agent_id: "custom".into(),
        name: "Custom".into(),
        command: vec!["codex".into()],
        kind: AgentKind::Codex as i32,
        ..Default::default()
    };
    store.upsert_agent(&agent, 1001)?;
    store.set_approval_mode("custom", ApprovalMode::ApproveAll, 1002)?;
    drop(store);
    // A previous engine knows nothing about the grant. It retains created_ms.
    let old = rusqlite::Connection::open(&path)?;
    assert_eq!(
        old.execute("UPDATE agent SET command = ? WHERE agent_id = 'custom'", [r#"["replacement"]"#])?,
        1
    );
    drop(old);
    let reopened = Store::open(&path, 1003)?;
    assert_eq!(reopened.approval_mode("custom")?, ApprovalMode::Auto);
    assert_eq!(reopened.approval_modes()?["custom"], ApprovalMode::Auto);
    Ok(())
}
