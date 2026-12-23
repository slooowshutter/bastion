//! A second Chief report can reuse the item ID and creation time.
mod common;
mod support;

use bastion_core::limits::CHIEF_TEXT_MAX_BYTES;
use bastion_net::version::{HostNumbers, check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{
    self, AnswerChiefItem, AnswerCurrentChiefItem, ChiefItem, ChiefItemKind as Kind, command::Body, command_result::Result as Outcome,
    host_event::Event,
};
use bastion_store::Store;
use bastion_term::registry::{HostSubscription, Upper};
use common::engine_world::EngineWorld;
use tokio::sync::broadcast::error::TryRecvError;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

async fn store<T: Send + 'static>(w: &EngineWorld, action: impl FnOnce(&Store) -> TestResult<T> + Send + 'static) -> TestResult<T> {
    let shared = w.store.clone();
    tokio::task::spawn_blocking(move || {
        let store = shared.lock().map_err(|_| "store lock")?;
        action(&store)
    })
    .await?
}

fn item(kind: Kind) -> ChiefItem {
    let labels = match kind {
        Kind::Result => [("right", "Looks right"), ("wrong", "Something is wrong")],
        Kind::Test => [("works", "Works"), ("does_not_work", "Does not work")],
        _ => [("1", "Private blue"), ("2", "Private green")],
    };
    let mut row = ChiefItem {
        item_id: new_id(),
        thread_id: new_id(),
        workspace_id: new_id(),
        title: "Private title".into(),
        body: "Private café".into(),
        kind: kind as i32,
        choices: labels
            .into_iter()
            .map(|(id, label)| pb::ChiefChoice {
                choice_id: id.into(),
                label: label.into(),
            })
            .collect(),
        created_ms: 10,
        ..Default::default()
    };
    if kind == Kind::Test {
        row.plan_id = new_id();
        row.lane_id = new_id();
    }
    row
}

async fn install(w: &EngineWorld, row: &ChiefItem) -> TestResult {
    let saved = row.clone();
    store(w, move |s| {
        s.put_chief_item(&saved)?;
        Ok(())
    })
    .await?;
    publish(w, vec![row.clone()]);
    Ok(())
}

fn publish(w: &EngineWorld, rows: Vec<ChiefItem>) {
    w.registry.publish(|snapshot| {
        snapshot.chief_items = rows;
        None
    });
}

fn changes(mut host: HostSubscription) -> TestResult<Vec<ChiefItem>> {
    let mut updates = vec![];
    loop {
        match host.events.try_recv() {
            Ok((_, Event::ChiefItemUpserted(item))) => updates.push(item),
            Ok(_) => {}
            Err(TryRecvError::Empty) => return Ok(updates),
            Err(error) => return Err(error.into()),
        }
    }
}

fn checked(item: &ChiefItem, choice_id: &str, note: &str) -> Body {
    Body::AnswerCurrentChiefItem(AnswerCurrentChiefItem {
        answer: Some(AnswerChiefItem {
            item_id: item.item_id.clone(),
            choice_id: choice_id.into(),
            note: note.into(),
        }),
        expected_item: Some(item.clone()),
    })
}

async fn refused(w: &EngineWorld, item: &ChiefItem, request: Body) -> TestResult {
    let Err(error) = w.run(request).await else {
        return Err("unexpected answer".into());
    };
    assert!(!error.message.is_empty());
    for private in ["Private", &item.item_id, &item.thread_id, &item.workspace_id] {
        assert!(private.is_empty() || !error.message.contains(private), "private diagnostic");
    }
    Ok(())
}

#[tokio::test]
async fn e4616_only_the_app_can_answer_and_a_repeat_cannot_replay_success() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let mut question = item(Kind::Question);
    question.choices.clear();
    question.workspace_id.clear();
    install(&w, &question).await?;
    let host = w.registry.subscribe_host();
    let mut old = host.snapshot.clone();
    assert!(old.supports_checked_chief_answers);
    HostNumbers::start(1, host.seq, &mut old);
    assert!(!old.supports_checked_chief_answers && old.chief_items.is_empty());
    let command = pb::Command {
        command_id: new_id(),
        body: Some(checked(&question, "", "  Private note\n")),
    };
    assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
    assert!(!w.engine.beside(&command));
    let denied = w.engine.execute_from(command.clone(), &support::cli()).await;
    assert!(matches!(denied.result, Some(Outcome::Error(error)) if error.message == "Use the app."));
    let caller = support::app();
    let Some(Outcome::ChiefItem(reply)) = w.engine.execute_from(command.clone(), &caller).await.result else {
        return Err("missing answer".into());
    };
    w.engine.connection_closed(&caller);
    assert!(reply.answered_ms >= question.created_ms);
    assert_eq!(
        reply,
        ChiefItem {
            note: "Private note".into(),
            answered_ms: reply.answered_ms,
            ..question
        }
    );
    let id = command.command_id.clone();
    let repeated = w.engine.execute_from(command, &support::device(&caller.device_id)).await;
    assert!(matches!(repeated.result, Some(Outcome::Error(_))));
    assert!(w.registry.host_snapshot().chief_items.is_empty());
    assert_eq!(changes(host)?.as_slice(), std::slice::from_ref(&reply));
    store(&w, move |s| {
        assert!(s.stored_result(&id, 0, 0)?.is_none());
        assert_eq!(s.chief_item(&reply.item_id)?, Some(reply));
        Ok(())
    })
    .await?;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4616_review_must_match_both_publication_and_storage_byte_for_byte() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let mut report = item(Kind::Result);
    report.decisions.push(pb::ChiefDecision {
        question: "Private decision".into(),
        answer: "Private yes".into(),
        at_ms: 8,
    });
    report.cost = "1 turn".into();
    report.pull_request_url = "https://example.invalid/Private".into();
    install(&w, &report).await?;
    let host = w.registry.subscribe_host();
    let changes_to_report: &[fn(&mut ChiefItem)] = &[
        |x| x.body = "Private cafe\u{301}".into(),
        |x| x.decisions[0].answer.push('!'),
        |x| x.choices.reverse(),
        |x| x.cost.clear(),
        |x| x.pull_request_url.clear(),
        |x| x.thread_id = new_id(),
        |x| x.workspace_id = new_id(),
        |x| x.created_ms += 1,
    ];
    for change in changes_to_report {
        let mut stale = report.clone();
        change(&mut stale);
        refused(&w, &stale, checked(&stale, "right", "")).await?;
    }
    let mut replacement = report.clone();
    replacement.body.push('!');
    for rows in [vec![], vec![report.clone(), report.clone()], vec![replacement.clone()]] {
        publish(&w, rows);
        refused(&w, &report, checked(&report, "right", "")).await?;
    }
    // The published replacement agrees with the owner, but the stored body differs.
    refused(&w, &replacement, checked(&replacement, "wrong", "Private reason")).await?;
    assert!(changes(host)?.is_empty());
    store(&w, move |s| {
        assert_eq!(s.open_items()?, [report]);
        Ok(())
    })
    .await?;
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4616_a_matching_but_malformed_item_or_answer_is_refused() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let question = item(Kind::Question);
    install(&w, &question).await?;
    let host = w.registry.subscribe_host();
    for request in [
        Body::AnswerCurrentChiefItem(AnswerCurrentChiefItem::default()),
        Body::AnswerCurrentChiefItem(AnswerCurrentChiefItem {
            expected_item: Some(question.clone()),
            answer: Some(AnswerChiefItem {
                item_id: new_id(),
                choice_id: "1".into(),
                note: "Private answer".into(),
            }),
        }),
        checked(&question, "Private other", ""),
        checked(&question, "", " \n"),
        checked(&question, "", &"é".repeat(CHIEF_TEXT_MAX_BYTES / 2 + 1)),
    ] {
        refused(&w, &question, request).await?;
    }
    let defects: &[fn(&mut ChiefItem)] = &[
        |x| x.thread_id = "Private thread".into(),
        |x| x.workspace_id = "Private workspace".into(),
        |x| x.created_ms = 0,
        |x| x.kind = Kind::Unspecified as i32,
        |x| x.choices[1].choice_id = "1".into(),
        |x| x.choices[1].choice_id.clear(),
        |x| x.choices[1].label = x.choices[0].label.clone(),
        |x| x.choices[1].label = "  ".into(),
        |x| x.choice_id = "2".into(),
        |x| x.note = "Private note".into(),
    ];
    for defect in defects {
        let mut bad = question.clone();
        defect(&mut bad);
        install(&w, &bad).await?;
        refused(&w, &bad, checked(&bad, "1", "")).await?;
    }
    assert!(changes(host)?.is_empty());
    for (kind, negative) in [(Kind::Result, "wrong"), (Kind::Test, "does_not_work")] {
        let row = item(kind);
        install(&w, &row).await?;
        if kind == Kind::Test {
            let mut previous = row.clone();
            previous.lane_id = new_id();
            refused(&w, &previous, checked(&previous, "works", "")).await?;
        }
        refused(&w, &row, checked(&row, negative, " \n")).await?;
        let Ok(Outcome::ChiefItem(reply)) = w.run(checked(&row, negative, " Private reason ")).await else {
            return Err("valid explanation refused".into());
        };
        assert_eq!(reply.choice_id, negative);
        assert_eq!(reply.note, "Private reason");
    }
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test]
async fn e4616_two_owners_get_one_winner_even_with_a_shared_command_id_or_a_legacy_client() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    for legacy in [false, true] {
        let row = item(Kind::Question);
        install(&w, &row).await?;
        let host = w.registry.subscribe_host();
        let id = new_id();
        let (second_id, second) = if legacy {
            (
                new_id(),
                Body::AnswerChiefItem(AnswerChiefItem {
                    item_id: row.item_id.clone(),
                    choice_id: "2".into(),
                    note: String::new(),
                }),
            )
        } else {
            (id.clone(), checked(&row, "2", ""))
        };
        let (left, right) = tokio::join!(w.run_with(&id, checked(&row, "1", "")), w.run_with(&second_id, second));
        let winner = match (left, right) {
            (Ok(Outcome::ChiefItem(reply)), Err(_)) if reply.choice_id == "1" => reply,
            (Err(_), Ok(Outcome::ChiefItem(reply))) if reply.choice_id == "2" => reply,
            _ => return Err("expected one winner with its own answer".into()),
        };
        assert!(w.registry.host_snapshot().chief_items.is_empty());
        assert_eq!(changes(host)?.as_slice(), std::slice::from_ref(&winner));
        store(&w, move |s| {
            assert_eq!(s.chief_item(&row.item_id)?, Some(winner));
            Ok(())
        })
        .await?;
    }
    w.registry.shutdown().await;
    Ok(())
}
