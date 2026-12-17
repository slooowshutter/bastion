//! The longest wait is a policy of one organization, enforced even for a chat with an explicit On.
mod common;

use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bastion_core::limits::{LIMIT_RESET_DAY_WAIT, LIMIT_RESET_GRACE};
use bastion_net::{devices::CLI_DEVICE_ID, version};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{
    self, ErrorCode, ReadResetWindow, checked_chat_action::Action, command::Body, command_result::Result as Outcome,
};
use bastion_term::registry::{Caller, Upper};
use common::codex_world::{CodexWorld, turn_completed};
use common::engine_world::EngineWorld;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

fn owner(w: &EngineWorld) -> TestResult<pb::Organization> {
    w.registry
        .host_snapshot()
        .organizations
        .into_iter()
        .next()
        .ok_or_else(|| "missing organization".into())
}

fn target(org: &pb::Organization) -> ReadResetWindow {
    ReadResetWindow {
        organization_id: org.organization_id.clone(),
        organization_name: org.name.clone(),
        created_ms: org.created_ms,
        expected_continue_at_reset: org.continue_at_reset.clone(),
    }
}

fn change(org: &pb::Organization, revision: &str, window: &str) -> Body {
    Body::SetResetWindow(pb::SetResetWindow {
        target: Some(target(org)),
        expected_revision: revision.into(),
        window: window.into(),
    })
}

async fn read(w: &EngineWorld, org: &pb::Organization, id: &str, window: &str) -> TestResult<String> {
    let key = target(org);
    let Ok(Outcome::ResetWindow(value)) = w.run_with(id, Body::ReadResetWindow(key.clone())).await else {
        return Err("the reset window was not returned".into());
    };
    assert_eq!(value.target, Some(key));
    assert_eq!(value.window, window);
    Ok(value.revision)
}

async fn save(w: &EngineWorld, org: &pb::Organization, revision: &str, window: &str) -> TestResult<String> {
    assert_eq!(w.run(change(org, revision, window)).await, Ok(Outcome::Done(pb::Done {})));
    let next = read(w, org, &new_id(), window).await?;
    assert!(is_valid_id(&next) && next != revision);
    Ok(next)
}

#[tokio::test]
async fn e4592_only_apps_can_read_or_write_even_when_a_receipt_exists() -> TestResult {
    let mut w = EngineWorld::new("exit 1").await;
    let org = owner(&w)?;
    let read_id = new_id();
    let write_id = new_id();
    let write = change(&org, "", "5h");
    assert!(read(&w, &org, &read_id, "any").await?.is_empty());
    assert_eq!(w.run_with(&write_id, write.clone()).await, Ok(Outcome::Done(pb::Done {})));
    let first = read(&w, &org, &read_id, "5h").await?;
    assert!(is_valid_id(&first));
    let cli = Caller {
        device_id: CLI_DEVICE_ID.into(),
        ..Default::default()
    };
    for (command_id, body) in [
        (read_id.clone(), Body::ReadResetWindow(target(&org))),
        (write_id.clone(), write.clone()),
    ] {
        let command = pb::Command {
            command_id,
            body: Some(body),
        };
        assert!(version::check_command(1, &command).is_err());
        assert!(version::check_command(2, &command).is_ok());
        let reply = w.engine.execute_from(command, &cli).await;
        assert!(matches!(reply.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
    }
    w.restart(true).await;
    assert_eq!(read(&w, &org, &read_id, "5h").await?, first);
    let second = save(&w, &org, &first, "5h").await?;
    let third = save(&w, &org, &second, "any").await?;
    assert_eq!(w.run_with(&write_id, write.clone()).await, Ok(Outcome::Done(pb::Done {})));
    assert_eq!(w.run(write).await.err().map(|e| e.code()), Some(ErrorCode::FailedPrecondition));
    assert_eq!(read(&w, &org, &read_id, "any").await?, third);
    assert_eq!(owner(&w)?, org);
    Ok(())
}

#[tokio::test]
async fn e4592_rejects_malformed_stale_or_disabled_writes_without_changing_the_window() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let org = owner(&w)?;
    for body in [
        Body::SetResetWindow(pb::SetResetWindow {
            window: "5h".into(),
            ..Default::default()
        }),
        change(&org, "", ""),
        change(&org, "", "24h "),
        change(&org, "", "5H"),
        change(&org, "bad revision", "any"),
    ] {
        assert_eq!(w.run(body).await.err().map(|e| e.code()), Some(ErrorCode::InvalidArgument));
    }
    for mutate in [
        |o: &mut pb::Organization| o.organization_id.clear(),
        |o: &mut pb::Organization| o.organization_id = new_id(),
        |o: &mut pb::Organization| o.created_ms = 0,
        |o: &mut pb::Organization| o.created_ms += 1,
        |o: &mut pb::Organization| o.name.push(' '),
        |o: &mut pb::Organization| o.continue_at_reset = "invalid".into(),
        |o: &mut pb::Organization| o.continue_at_reset = if o.continue_at_reset.is_empty() { "on" } else { "" }.into(),
    ] {
        let mut stale = org.clone();
        mutate(&mut stale);
        assert!(w.run(Body::ReadResetWindow(target(&stale))).await.is_err());
        assert!(w.run(change(&stale, "", "24h")).await.is_err());
    }
    let revision = save(&w, &org, "", "24h").await?;
    let disable = Body::SetResetDefault(pb::SetResetDefault {
        organization_id: org.organization_id.clone(),
        organization_name: org.name.clone(),
        created_ms: org.created_ms,
        expected_continue_at_reset: org.continue_at_reset.clone(),
        continue_at_reset: "off".into(),
    });
    let Ok(Outcome::Organization(off)) = w.run(disable).await else {
        return Err("could not disable automatic restart".into());
    };
    for old_or_disabled in [&org, &off] {
        assert_eq!(
            w.run(change(old_or_disabled, &revision, "any")).await.err().map(|e| e.code()),
            Some(ErrorCode::FailedPrecondition)
        );
    }
    assert_eq!(read(&w, &off, &new_id(), "24h").await?, revision);
    Ok(())
}

#[tokio::test]
async fn e4592_competing_clients_cannot_overwrite_each_other_or_change_another_organization() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let org = owner(&w)?;
    let Ok(Outcome::Organization(other)) = w
        .run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: new_id(),
            name: "Other team".into(),
        }))
        .await
    else {
        return Err("could not add a second organization".into());
    };
    let choice = save(&w, &org, "", "any").await?;
    let result = tokio::join!(w.run(change(&org, &choice, "5h")), w.run(change(&org, &choice, "24h")));
    let (winner, loser) = match result {
        (Ok(Outcome::Done(_)), Err(e)) => ("5h", e),
        (Err(e), Ok(Outcome::Done(_))) => ("24h", e),
        _ => return Err("expected a single accepted change".into()),
    };
    assert_eq!(loser.code(), ErrorCode::FailedPrecondition);
    let revision = read(&w, &org, &new_id(), winner).await?;
    assert!(is_valid_id(&revision) && revision != choice);
    assert!(read(&w, &other, &new_id(), "any").await?.is_empty());
    assert!(w.run(change(&other, &revision, "5h")).await.is_err());
    Ok(())
}

fn checked(chat: &pb::Chat, on: bool) -> Body {
    Body::CheckedChatAction(pb::CheckedChatAction {
        expected: Some(chat.clone()),
        action: Some(Action::ContinueAtReset(on)),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e4592_a_held_reset_survives_restart_can_be_rearmed_and_allows_manual_retry() -> TestResult {
    let mut c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
    let org = owner(&c.w)?;
    assert_eq!(c.project.organization_id, org.organization_id);
    let reset = Duration::from_secs((SystemTime::now().duration_since(UNIX_EPOCH)? + LIMIT_RESET_DAY_WAIT).as_secs());
    let due = u64::try_from((reset + LIMIT_RESET_GRACE).as_millis())?;
    tokio::task::block_in_place(|| {
        c.set("mode", "limit-reset");
        c.set("limit", "");
        c.set("resets-at", &reset.as_secs().to_string());
    });
    let id = c.chat().await.chat_id;
    c.send(&id, "Reply with the single word pong").await;
    c.wait_listed(&id, "the default arms the actual reset", |chat| {
        chat.state() == pb::SessionState::LimitWait && chat.continues_at_ms == due
    })
    .await;
    let armed = c.listed(&id);
    assert_eq!(armed.reset_too_far, None);
    let short = save(&c.w, &org, "", "5h").await?;
    c.wait_listed(&id, "the shorter window cancels the timer", |chat| chat.reset_too_far == Some(true))
        .await;
    let held = c.listed(&id);
    assert_eq!(held.continues_at_ms, 0);
    assert_eq!(held.continue_at_reset, armed.continue_at_reset);
    assert_eq!(held.resets_at_ms, armed.resets_at_ms);
    assert_eq!(held.last_turn, armed.last_turn);
    assert_eq!(held.queued, armed.queued);
    for version in [1, 2] {
        let visible = (version == 2).then_some(true);
        let mut snapshot = c.w.registry.host_snapshot();
        version::HostNumbers::start(version, 0, &mut snapshot);
        let listed = snapshot.chats.iter().find(|row| row.chat_id == id).ok_or("missing waiting chat")?;
        assert_eq!(listed.reset_too_far, visible);
        let mut session = pb::SessionReset {
            chat: Some(held.clone()),
            ..Default::default()
        };
        version::rewrite_session_reset(version, &mut session);
        assert_eq!(session.chat.and_then(|chat| chat.reset_too_far), visible);
    }
    let legacy = Body::UpdateChat(pb::UpdateChat {
        chat_id: id.clone(),
        continue_at_reset: Some(true),
        ..Default::default()
    });
    for body in [checked(&held, true), legacy] {
        assert_eq!(c.run(body).await.err().map(|e| e.code()), Some(ErrorCode::FailedPrecondition));
        assert_eq!(c.listed(&id).continue_at_reset, armed.continue_at_reset);
    }
    c.w.restart(true).await;
    c.wait_listed(&id, "journal replay restores the held wait", |chat| {
        chat.state() == pb::SessionState::LimitWait && chat.reset_too_far == Some(true)
    })
    .await;
    assert_eq!(c.listed(&id).continues_at_ms, 0);
    assert_eq!(c.listed(&id).continue_at_reset, armed.continue_at_reset);
    let day = save(&c.w, &org, &short, "24h").await?;
    c.wait_listed(&id, "the longer reviewed window re-arms the same wait", |chat| {
        chat.reset_too_far.is_none() && chat.continues_at_ms == due
    })
    .await;
    assert_eq!(c.run(checked(&c.listed(&id), true)).await, Ok(Outcome::Done(pb::Done {})));
    let short = save(&c.w, &org, &day, "5h").await?;
    c.wait_listed(&id, "an individual On cannot bypass the window", |chat| {
        chat.reset_too_far == Some(true)
    })
    .await;
    assert_eq!(c.listed(&id).continue_at_reset, "on");
    assert_eq!(c.listed(&id).continues_at_ms, 0);
    assert_eq!(c.run(checked(&c.listed(&id), false)).await, Ok(Outcome::Done(pb::Done {})));
    let any = save(&c.w, &org, &short, "any").await?;
    let off = c.listed(&id);
    assert_eq!(off.continue_at_reset, "off");
    assert_eq!(off.continues_at_ms, 0);
    assert_eq!(off.reset_too_far, None);
    assert_eq!(c.run(checked(&off, true)).await, Ok(Outcome::Done(pb::Done {})));
    save(&c.w, &org, &any, "5h").await?;
    c.wait_listed(&id, "manual retry from a held reset", |chat| chat.reset_too_far == Some(true))
        .await;
    assert_eq!(tokio::task::block_in_place(|| c.sent_requests(&id, "turn/start").len()), 1);
    tokio::fs::remove_file(c.bin.join("limit")).await?;
    c.retry(&id).await;
    let events = c.turns(&id, 2).await;
    let turns: Vec<_> = events.iter().filter_map(turn_completed).collect();
    assert_eq!(turns.len(), 2);
    assert!(turns[0].limit);
    assert_eq!(turns[1].status(), pb::TurnStatus::Completed);
    c.wait_listed(&id, "manual retry clears the hold", |chat| {
        chat.state() == pb::SessionState::Idle && chat.reset_too_far.is_none()
    })
    .await;
    c.w.engine.stop_agents().await;
    Ok(())
}
