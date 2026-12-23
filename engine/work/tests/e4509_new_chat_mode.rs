//! Selection for new chats is independent of switching at a limit.
mod common;

use std::time::{SystemTime, UNIX_EPOCH};

use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{self, ErrorCode, ReadClaudeNewChatMode, command::Body, command_result::Result as Outcome};
use bastion_store::{LimitSampleRow, UsageRows};
use bastion_term::registry::{Caller, Upper};
use common::claude_world::ClaudeWorld;
use common::engine_world::EngineWorld;
use prost::Message;
use tokio::runtime::Runtime;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

async fn configure(w: &EngineWorld) -> TestResult<pb::Organization> {
    let mut org = w
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .next()
        .ok_or("missing organization")?;
    org.accounts = [("claude", "a"), ("codex", "code"), ("claude", "b"), ("claude", "c")]
        .into_iter()
        .map(|(agent, name)| pb::AgentAccount {
            account_id: new_id(),
            agent: agent.into(),
            name: name.into(),
        })
        .collect();
    org.git_name = "Editor".into();
    org.git_email = "editor@example.invalid".into();
    org.account_change = "automatic".into();
    org.continue_at_reset = "off".into();
    update(w, &org).await;
    Ok(org)
}

async fn update(w: &EngineWorld, org: &pb::Organization) {
    let update = Body::UpdateOrganization(pb::UpdateOrganization {
        organization: Some(org.clone()),
    });
    assert_eq!(w.run(update).await, Ok(Outcome::Organization(org.clone())));
}

fn target(org: &pb::Organization) -> ReadClaudeNewChatMode {
    ReadClaudeNewChatMode {
        organization_id: org.organization_id.clone(),
        organization_name: org.name.clone(),
        created_ms: org.created_ms,
        expected_accounts: org.accounts.clone(),
    }
}

fn set(org: &pb::Organization, revision: &str, mode: &str) -> Body {
    Body::SetClaudeNewChatMode(pb::SetClaudeNewChatMode {
        target: Some(target(org)),
        expected_revision: revision.into(),
        mode: mode.into(),
    })
}

async fn read(w: &EngineWorld, org: &pb::Organization, id: &str, expected: &str) -> TestResult<String> {
    let key = target(org);
    let Ok(Outcome::ClaudeNewChatMode(value)) = w.run_with(id, Body::ReadClaudeNewChatMode(key.clone())).await else {
        return Err("missing Claude account choice".into());
    };
    assert_eq!(value.target, Some(key));
    assert_eq!(value.mode, expected);
    Ok(value.revision)
}

#[test]
fn e4509_reads_are_live_writes_deduplicate_and_only_apps_can_use_them() -> TestResult {
    let rt = Runtime::new()?;
    let mut w = rt.block_on(EngineWorld::new("exit 1"));
    let org = rt.block_on(configure(&w))?;
    let read_id = new_id();
    let write_id = new_id();
    let write = set(&org, "", "most-room");
    assert!(rt.block_on(read(&w, &org, &read_id, "ordered"))?.is_empty());
    assert_eq!(rt.block_on(w.run_with(&write_id, write.clone())), Ok(Outcome::Done(pb::Done {})));
    let revision = rt.block_on(read(&w, &org, &read_id, "most-room"))?;
    assert!(is_valid_id(&revision));
    {
        let store = w.store.lock().map_err(|_| "store lock")?;
        assert!(store.stored_result(&read_id, 0, 0)?.is_none());
        let receipt = store.stored_result(&write_id, 0, 0)?.ok_or("missing write receipt")?;
        assert_eq!(
            pb::CommandResult::decode(receipt.as_slice())?.result,
            Some(Outcome::Done(pb::Done {}))
        );
    }
    let cli = Caller {
        device_id: CLI_DEVICE_ID.into(),
        ..Default::default()
    };
    for (command_id, body) in [
        (read_id.clone(), Body::ReadClaudeNewChatMode(target(&org))),
        (write_id.clone(), write.clone()),
    ] {
        let command = pb::Command {
            command_id,
            body: Some(body),
        };
        assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
        let answer = rt.block_on(w.engine.execute_from(command, &cli));
        assert!(matches!(answer.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
    }
    rt.block_on(w.restart(true));
    assert_eq!(rt.block_on(read(&w, &org, &read_id, "most-room"))?, revision);
    assert_eq!(rt.block_on(w.run(set(&org, &revision, "ordered"))), Ok(Outcome::Done(pb::Done {})));
    let restored = rt.block_on(read(&w, &org, &read_id, "ordered"))?;
    assert!(is_valid_id(&restored) && restored != revision);
    assert_eq!(rt.block_on(w.run_with(&write_id, write.clone())), Ok(Outcome::Done(pb::Done {})));
    assert!(rt.block_on(w.run(write)).is_err());
    assert_eq!(rt.block_on(read(&w, &org, &read_id, "ordered"))?, restored);
    assert_eq!(w.registry.host_snapshot().organizations, [org]);
    Ok(())
}

#[tokio::test]
async fn e4509_rejects_missing_stale_and_ambiguous_targets() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let org = configure(&w).await?;
    for body in [
        Body::SetClaudeNewChatMode(pb::SetClaudeNewChatMode {
            mode: "most-room".into(),
            ..Default::default()
        }),
        set(&org, "", "automatic"),
        set(&org, "bad revision", "most-room"),
    ] {
        assert_eq!(w.run(body).await.err().map(|e| e.code()), Some(ErrorCode::InvalidArgument));
    }
    for change in [
        |o: &mut pb::Organization| o.organization_id.clear(),
        |o: &mut pb::Organization| o.organization_id = new_id(),
        |o: &mut pb::Organization| o.created_ms = 0,
        |o: &mut pb::Organization| o.created_ms += 1,
        |o: &mut pb::Organization| o.name.push_str(" old"),
        |o: &mut pb::Organization| o.accounts.swap(0, 2),
        |o: &mut pb::Organization| o.accounts[1].name.push_str(" old"),
        |o: &mut pb::Organization| o.accounts[2].account_id = o.accounts[0].account_id.clone(),
        |o: &mut pb::Organization| o.accounts[3].agent = "codex".into(),
    ] {
        let mut stale = org.clone();
        change(&mut stale);
        assert!(w.run(Body::ReadClaudeNewChatMode(target(&stale))).await.is_err());
        assert!(w.run(set(&stale, "", "most-room")).await.is_err());
    }
    assert!(read(&w, &org, &new_id(), "ordered").await?.is_empty());
    let mut ambiguous = org.clone();
    ambiguous.accounts[2].name = "A".into();
    let mut no_claude = org;
    no_claude.accounts.retain(|a| a.agent != "claude");
    for invalid in [ambiguous, no_claude] {
        update(&w, &invalid).await;
        assert!(w.run(Body::ReadClaudeNewChatMode(target(&invalid))).await.is_err());
        assert!(w.run(set(&invalid, "", "most-room")).await.is_err());
    }
    Ok(())
}

#[tokio::test]
async fn e4509_only_one_edit_wins_and_promoting_even_the_first_restores_order() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let mut org = configure(&w).await?;
    let (left, right) = tokio::join!(w.run(set(&org, "", "most-room")), w.run(set(&org, "", "most-room")));
    let rejected = match (left, right) {
        (Ok(Outcome::Done(_)), Err(e)) | (Err(e), Ok(Outcome::Done(_))) => e,
        _ => return Err("expected exactly one edit".into()),
    };
    assert_eq!(rejected.code(), ErrorCode::FailedPrecondition);
    let revision = read(&w, &org, &new_id(), "most-room").await?;
    org.account_change = "manual".into();
    update(&w, &org).await;
    assert_eq!(read(&w, &org, &new_id(), "most-room").await?, revision);
    for index in [0, 2] {
        let before = read(&w, &org, &new_id(), "most-room").await?;
        let choose = Body::PreferClaudeAccount(pb::PreferClaudeAccount {
            organization_id: org.organization_id.clone(),
            organization_name: org.name.clone(),
            expected_accounts: org.accounts.clone(),
            account_id: org.accounts[index].account_id.clone(),
        });
        org.accounts.swap(0, index);
        assert_eq!(w.run(choose).await, Ok(Outcome::Organization(org.clone())));
        let after = read(&w, &org, &new_id(), "ordered").await?;
        assert!(is_valid_id(&after) && after != before);
        assert!(w.run(set(&org, &before, "most-room")).await.is_err());
        assert_eq!(w.run(set(&org, &after, "most-room")).await, Ok(Outcome::Done(pb::Done {})));
        assert_eq!(w.registry.host_snapshot().organizations, [org.clone()]);
    }
    Ok(())
}

#[test]
fn e4509_only_an_unnamed_ordinary_claude_chat_uses_most_room_and_keeps_it_at_launch() -> TestResult {
    let rt = Runtime::new()?;
    let a = rt.block_on(ClaudeWorld::new());
    let c = &a.c;
    let w = &c.w;
    let org = rt.block_on(configure(w))?;
    let ts_ms = u64::try_from(SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis())?;
    let limits = [
        ("a", "five_hour", 75.0),
        ("b", "Current session", 25.0),
        ("c", "five_hour", 1.0),
        ("c", "seven_day", 100.0),
    ]
    .into_iter()
    .map(|(account, window, used)| LimitSampleRow {
        ts_ms,
        account: account.into(),
        agent: "claude".into(),
        window: window.into(),
        used_percent: Some(used),
        resets_at_ms: None,
        status: "allowed".into(),
        source: "probe".into(),
        trigger: "turn_end".into(),
        chat_id: None,
        turn_id: None,
    })
    .collect();
    w.store.lock().map_err(|_| "store lock")?.insert_usage(&UsageRows {
        limits,
        ..Default::default()
    })?;
    let ordered = rt.block_on(a.claude_chat());
    assert_eq!(ordered.account, "a");
    assert_eq!(rt.block_on(w.run(set(&org, "", "most-room"))), Ok(Outcome::Done(pb::Done {})));
    assert_eq!(c.listed(&ordered.chat_id).account, "a");
    assert!(matches!(rt.block_on(c.chat_of("claude", "c")), Ok(chat) if chat.account == "c"));
    assert_eq!(rt.block_on(c.chat()).account, "code");
    let Ok(Outcome::Chief(home)) = rt.block_on(w.run(Body::OpenChief(pb::OpenChief {}))) else {
        return Err("missing Chief workspace".into());
    };
    assert_eq!(rt.block_on(a.claude_chat_in(&home.workspace_id)).account, "a");
    let automatic = rt.block_on(a.claude_chat());
    assert_eq!(automatic.account, "b");
    rt.block_on(c.send(&automatic.chat_id, "start"));
    rt.block_on(a.passes(&automatic.chat_id, 1));
    assert_eq!(c.listed(&automatic.chat_id).account, "b");
    assert_eq!(a.claude_starts().len(), 1);
    let revision = rt.block_on(read(w, &org, &new_id(), "most-room"))?;
    assert_eq!(rt.block_on(w.run(set(&org, &revision, "ordered"))), Ok(Outcome::Done(pb::Done {})));
    assert_eq!(rt.block_on(a.claude_chat()).account, "a");
    rt.block_on(c.send(&automatic.chat_id, "continue"));
    rt.block_on(a.passes(&automatic.chat_id, 2));
    assert_eq!(c.listed(&automatic.chat_id).account, "b");
    assert_eq!(a.claude_starts().len(), 1);
    rt.block_on(w.engine.stop_agents());
    Ok(())
}
