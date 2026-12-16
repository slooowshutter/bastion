//! Chief history comes from persisted answers, independently of the open-item stream.
mod common;
mod support;

use bastion_core::limits::{CHIEF_ANSWER_WINDOW, CHIEF_ANSWERS_MAX};
use bastion_net::version::check_command;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{
    self, ChiefItem, ChiefItemKind as Kind, ChiefReceipt, ChiefReceiptOutcome as Answer, ReadChiefAnswers, command::Body,
    command_result::Result as Outcome,
};
use bastion_store::Store;
use bastion_term::registry::Upper;
use common::engine_world::EngineWorld;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

async fn store<T: Send + 'static>(w: &EngineWorld, action: impl FnOnce(&Store) -> TestResult<T> + Send + 'static) -> TestResult<T> {
    let shared = w.store.clone();
    tokio::task::spawn_blocking(move || {
        let store = shared.lock().map_err(|_| "store lock")?;
        action(&store)
    })
    .await?
}

fn item(kind: Kind, choice: &str, answered_ms: u64) -> ChiefItem {
    let choices: &[(&str, &str)] = match kind {
        Kind::Result => &[("right", "Looks right"), ("wrong", "Something is wrong")],
        Kind::Test => &[("works", "Works"), ("does_not_work", "Does not work")],
        _ => &[],
    };
    ChiefItem {
        item_id: new_id(),
        thread_id: new_id(),
        workspace_id: new_id(),
        title: "private title".into(),
        body: "private body".into(),
        kind: kind as i32,
        choices: choices
            .iter()
            .map(|&(id, label)| pb::ChiefChoice {
                choice_id: id.into(),
                label: label.into(),
            })
            .collect(),
        choice_id: choice.into(),
        note: if answered_ms == 0 { String::new() } else { "private note".into() },
        created_ms: 1,
        answered_ms,
        ..Default::default()
    }
}

fn receipt(item: &ChiefItem, outcome: Answer) -> ChiefReceipt {
    ChiefReceipt {
        item_id: item.item_id.clone(),
        answered_ms: item.answered_ms,
        outcome: outcome as i32,
    }
}

fn read(from_ms: u64, to_ms: u64) -> Body {
    Body::ReadChiefAnswers(ReadChiefAnswers { from_ms, to_ms })
}

fn report(from_ms: u64, to_ms: u64, receipts: Vec<ChiefReceipt>, cut: bool) -> Outcome {
    Outcome::ChiefAnswers(pb::ChiefAnswers {
        target: Some(ReadChiefAnswers { from_ms, to_ms }),
        receipts,
        cut,
    })
}

#[tokio::test]
async fn e4548_only_the_app_can_read_a_persisted_answer_without_reopening_or_reanswering() -> TestResult {
    let mut w = EngineWorld::new("exit 1").await;
    let (question, pending) = store(&w, |s| {
        let question = item(Kind::Question, "", 0);
        let pending = item(Kind::Question, "", 0);
        s.put_chief_item(&question)?;
        s.put_chief_item(&pending)?;
        Ok((question, pending))
    })
    .await?;
    let answer = Body::AnswerChiefItem(pb::AnswerChiefItem {
        item_id: question.item_id,
        note: "private answer".into(),
        ..Default::default()
    });
    let Ok(Outcome::ChiefItem(answered)) = w.run(answer.clone()).await else {
        return Err("Chief did not accept the answer".into());
    };
    w.restart(true).await;
    assert!(w.registry.host_snapshot().chief_items.as_slice() == std::slice::from_ref(&pending));
    let at = answered.answered_ms;
    let id = new_id();
    let cmd = pb::Command {
        command_id: id.clone(),
        body: Some(read(at, at + 1)),
    };
    assert!(check_command(1, &cmd).is_err() && check_command(2, &cmd).is_ok());
    assert!(w.engine.beside(&cmd));
    let denied = w.engine.execute_from(cmd.clone(), &support::cli()).await;
    assert!(matches!(denied.result, Some(Outcome::Error(error)) if error.message == "Use the app."));
    let caller = support::app();
    let first = w.engine.execute_from(cmd.clone(), &caller).await;
    w.engine.connection_closed(&caller);
    let original = receipt(&answered, Answer::QuestionAnswered);
    assert_eq!(first.result, Some(report(at, at + 1, vec![original.clone()], false)));
    let additional = store(&w, move |s| {
        assert!(s.stored_result(&id, 0, 0)?.is_none());
        assert!(s.open_items()? == [pending]);
        assert!(s.chief_item(&answered.item_id)? == Some(answered));
        let other = item(Kind::Question, "", at);
        s.put_chief_item(&other)?;
        Ok(receipt(&other, Answer::QuestionAnswered))
    })
    .await?;
    let next = w.engine.execute_from(cmd, &support::device(&caller.device_id)).await;
    assert_eq!(next.result, Some(report(at, at + 1, vec![additional, original], false)));
    assert_eq!(w.registry.host_snapshot().chief_items.len(), 1);
    assert!(matches!(w.run(answer).await, Err(e) if e.code == pb::ErrorCode::FailedPrecondition as i32));
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4548_overlapping_same_id_reads_keep_their_own_bounds_and_all_five_outcomes() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let (earlier, later) = store(&w, |s| {
        let mut question = item(Kind::Question, "1", 10);
        question.note.clear();
        question.choices.push(pb::ChiefChoice {
            choice_id: "1".into(),
            label: "private choice".into(),
        });
        let right = item(Kind::Result, "right", 11);
        let wrong = item(Kind::Result, "wrong", 12);
        let works = item(Kind::Test, "works", 13);
        let failed = item(Kind::Test, "does_not_work", 14);
        for row in [&question, &right, &wrong, &works, &failed] {
            s.put_chief_item(row)?;
        }
        Ok((
            vec![receipt(&right, Answer::LooksRight), receipt(&question, Answer::QuestionAnswered)],
            vec![
                receipt(&failed, Answer::DoesNotWork),
                receipt(&works, Answer::Works),
                receipt(&wrong, Answer::SomethingWrong),
            ],
        ))
    })
    .await?;
    let id = new_id();
    let (first, second) = tokio::join!(w.run_with(&id, read(10, 12)), w.run_with(&id, read(12, 15)));
    assert_eq!(first, Ok(report(10, 12, earlier, false)));
    assert_eq!(second, Ok(report(12, 15, later, false)));
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4548_a_full_page_is_truncated_only_if_another_answer_exists() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let mut page = store(&w, |s| {
        let mut entries = Vec::new();
        for _ in 0..CHIEF_ANSWERS_MAX {
            let row = item(Kind::Question, "", 5);
            s.put_chief_item(&row)?;
            entries.push(receipt(&row, Answer::QuestionAnswered));
        }
        entries.reverse();
        Ok(entries)
    })
    .await?;
    let end = 5 + u64::try_from(CHIEF_ANSWER_WINDOW.as_millis())?;
    assert_eq!(w.run(read(5, end)).await, Ok(report(5, end, page.clone(), false)));
    let newest = store(&w, move |s| {
        let row = item(Kind::Question, "", end - 1);
        s.put_chief_item(&row)?;
        Ok(receipt(&row, Answer::QuestionAnswered))
    })
    .await?;
    page.insert(0, newest);
    page.truncate(CHIEF_ANSWERS_MAX);
    assert_eq!(w.run(read(5, end)).await, Ok(report(5, end, page, true)));
    for invalid in [read(0, 1), read(5, 5), read(5, 4), read(5, end + 1), read(u64::MAX - 1, u64::MAX)] {
        assert!(matches!(w.run(invalid).await, Err(e) if e.code == pb::ErrorCode::InvalidArgument as i32));
    }
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4548_bad_answer_rejects_the_whole_read_without_private_diagnostics() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let valid = store(&w, |s| {
        let row = item(Kind::Result, "right", 8);
        s.put_chief_item(&row)?;
        s.put_chief_item(&item(Kind::Test, "private invalid choice", 7))?;
        Ok(receipt(&row, Answer::LooksRight))
    })
    .await?;
    let Err(error) = w.run(read(7, 9)).await else {
        return Err("accepted a malformed answer".into());
    };
    assert_eq!(error.code, pb::ErrorCode::Internal as i32);
    assert!(!error.message.is_empty() && !error.message.contains("private"));
    assert_eq!(w.run(read(8, 9)).await, Ok(report(8, 9, vec![valid], false)));
    assert_eq!(w.run(read(9, 10)).await, Ok(report(9, 10, Vec::new(), false)));
    w.registry.shutdown().await;
    Ok(())
}
