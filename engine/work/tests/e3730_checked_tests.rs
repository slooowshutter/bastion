//! The iPhone may still be showing an older workspace or review. Exercise the
//! real command dispatch, progress stream, answer table and stand-in agent.
mod common;
mod support;

use bastion_core::limits::{TEST_LATER_FOR, TEST_NOTE_MAX_BYTES};
use bastion_net::version::check_command;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{self, AnswerCurrentTest, AnswerTestItem, ErrorCode, TestAnswer, TestItem, command::Body};
use bastion_store::test_answers::TestAnswerRow;
use bastion_term::registry::Upper;
use bastion_work::progress::fix_prompt;
use common::claude_world::ClaudeWorld;
use common::engine_world::EngineWorld;
use tokio::fs;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

const REVIEW: &str = r#"{"items":[
    {"id":"menu","title":"Test Café","url":"/menu","steps":["Ouvrir","Fermer"],"expect":"Fermé"},
    {"id":"other","title":"Second"}
]}"#;

fn published(w: &EngineWorld, id: &str) -> TestResult<pb::WorkspaceProgress> {
    w.registry
        .subscribe_host()
        .snapshot
        .workspace_progress
        .into_iter()
        .find(|progress| progress.workspace_id == id)
        .ok_or_else(|| "missing progress".into())
}

async fn install(w: &EngineWorld, ws: &pb::Workspace) -> TestResult {
    let dir = w.folder(&ws.workspace_id).join(".context");
    fs::create_dir_all(&dir).await?;
    fs::write(dir.join("review.json"), REVIEW).await?;
    // The existing command publishes the initial open items before replying.
    let open = AnswerTestItem {
        workspace_id: ws.workspace_id.clone(),
        item_id: "menu".into(),
        answer: TestAnswer::Open as i32,
        ..Default::default()
    };
    assert!(matches!(w.run(Body::AnswerTestItem(open)).await, Ok(Outcome::Done(_))));
    assert_eq!(published(w, &ws.workspace_id)?.tests.len(), 2);
    Ok(())
}

fn shown(w: &EngineWorld, ws: &pb::Workspace, id: &str, choice: TestAnswer, note: &str) -> TestResult<AnswerCurrentTest> {
    let progress = published(w, &ws.workspace_id)?;
    let item = progress.tests.into_iter().find(|item| item.id == id).ok_or("missing item")?;
    Ok(AnswerCurrentTest {
        answer: Some(AnswerTestItem {
            workspace_id: ws.workspace_id.clone(),
            item_id: id.into(),
            answer: choice as i32,
            note: note.into(),
        }),
        expected_item: Some(item),
        project_id: ws.project_id.clone(),
        branch: ws.branch.clone(),
        workspace_created_ms: ws.created_ms,
        progress_updated_ms: progress.updated_ms,
    })
}

async fn stored(w: &EngineWorld, ws: &pb::Workspace) -> TestResult<Vec<TestAnswerRow>> {
    let store = w.store.clone();
    let id = ws.workspace_id.clone();
    let rows = tokio::task::spawn_blocking(move || {
        let store = store.lock().map_err(|error| error.to_string())?;
        store.test_answers(&id).map_err(|error| error.to_string())
    })
    .await??;
    Ok(rows)
}

fn refused(outcome: Result<Outcome, pb::Error>) {
    let Err(error) = outcome else { panic!("stale answer accepted") };
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    assert!(!error.message.is_empty());
    for private in ["private-note", "Test Café", "Ouvrir", "private-source", "review.json"] {
        assert!(!error.message.contains(private), "review or prompt leaked");
    }
}

async fn decline(w: &EngineWorld, request: AnswerCurrentTest) {
    refused(w.run(Body::AnswerCurrentTest(request)).await);
}

#[tokio::test(flavor = "multi_thread")]
async fn e3730_app_only_current_items_publish_works_and_later_and_disallow_reanswering() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let ws = w.workspace(&project.project_id).await;
    install(&w, &ws).await?;
    let works = shown(&w, &ws, "menu", TestAnswer::Works, "")?;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::AnswerCurrentTest(works.clone())),
    };
    assert!(check_command(1, &command).is_err());
    assert!(check_command(2, &command).is_ok());
    let reply = w.engine.execute_from(command, &support::cli()).await;
    let Some(Outcome::Error(error)) = reply.result else {
        panic!("cli answered a test")
    };
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "Use the app.")
    );
    assert!(stored(&w, &ws).await?.is_empty());

    let old = shown(&w, &ws, "other", TestAnswer::DoesNotWork, "private-note")?;
    assert!(matches!(w.run(Body::AnswerCurrentTest(works.clone())).await, Ok(Outcome::Done(_))));
    assert_eq!(published(&w, &ws.workspace_id)?.tests[0].answer(), TestAnswer::Works);
    decline(&w, works).await;
    decline(&w, old).await;
    let closed = shown(&w, &ws, "menu", TestAnswer::DoesNotWork, "private-note")?;
    decline(&w, closed).await;
    let later = shown(&w, &ws, "other", TestAnswer::Later, "")?;
    assert!(matches!(w.run(Body::AnswerCurrentTest(later)).await, Ok(Outcome::Done(_))));
    let tests = published(&w, &ws.workspace_id)?.tests;
    let rows = stored(&w, &ws).await?;
    assert_eq!(rows.len(), 2);
    assert_eq!(
        (rows[0].answer, rows[0].title.as_str(), rows[0].url.as_str()),
        (TestAnswer::Works, "Test Café", "/menu")
    );
    assert_eq!(tests[1].answer(), TestAnswer::Later);
    assert_eq!(rows[1].later_until_ms, rows[1].answered_ms + TEST_LATER_FOR.as_millis() as u64);
    assert_eq!(rows[1].later_until_ms, tests[1].later_until_ms);
    assert!(w.registry.subscribe_host().snapshot.chats.is_empty());
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e3730_rejects_bad_answers_and_any_mismatch_in_the_raw_open_item() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let ws = w.workspace(&project.project_id).await;
    install(&w, &ws).await?;
    let before = published(&w, &ws.workspace_id)?;
    let shown = shown(&w, &ws, "menu", TestAnswer::DoesNotWork, "private-note")?;
    let answer = shown.answer.clone().ok_or("missing answer")?;
    let item = shown.expected_item.clone().ok_or("missing item")?;
    for request in [
        AnswerCurrentTest {
            answer: None,
            ..shown.clone()
        },
        AnswerCurrentTest {
            expected_item: None,
            ..shown.clone()
        },
        AnswerCurrentTest {
            project_id: new_id(),
            ..shown.clone()
        },
        AnswerCurrentTest {
            branch: "other".into(),
            ..shown.clone()
        },
        AnswerCurrentTest {
            workspace_created_ms: ws.created_ms + 1,
            ..shown.clone()
        },
        AnswerCurrentTest {
            progress_updated_ms: before.updated_ms + 1,
            ..shown.clone()
        },
    ] {
        decline(&w, request).await;
    }
    for value in [
        TestAnswer::Open as i32,
        TestAnswer::Unspecified as i32,
        i32::MAX,
        TestAnswer::Works as i32,
        TestAnswer::Later as i32,
    ] {
        let mut bad = answer.clone();
        bad.answer = value;
        if value != TestAnswer::Works as i32 && value != TestAnswer::Later as i32 {
            bad.note.clear();
        }
        let mut request = shown.clone();
        request.answer = Some(bad);
        decline(&w, request).await;
    }
    for bad in [
        AnswerTestItem {
            workspace_id: new_id(),
            ..answer.clone()
        },
        AnswerTestItem {
            item_id: "other".into(),
            ..answer.clone()
        },
    ] {
        let mut request = shown.clone();
        request.answer = Some(bad);
        decline(&w, request).await;
    }
    let mut reversed = item.clone();
    reversed.steps.reverse();
    for bad in [
        reversed,
        TestItem {
            id: "other".into(),
            ..item.clone()
        },
        TestItem {
            title: "Test Cafe\u{301}".into(),
            ..item.clone()
        },
        TestItem {
            url: "/other".into(),
            ..item.clone()
        },
        TestItem {
            expect: "Ouvert".into(),
            ..item.clone()
        },
        TestItem {
            answer: TestAnswer::Works as i32,
            ..item.clone()
        },
        TestItem {
            note: "private-note".into(),
            ..item.clone()
        },
        TestItem {
            answered_ms: 1,
            ..item.clone()
        },
        TestItem {
            later_until_ms: 1,
            ..item.clone()
        },
    ] {
        let mut request = shown.clone();
        request.expected_item = Some(bad);
        decline(&w, request).await;
    }
    assert!(stored(&w, &ws).await?.is_empty());
    assert!(w.registry.subscribe_host().snapshot.chats.is_empty());
    assert_eq!(published(&w, &ws.workspace_id)?.tests, before.tests);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e3730_rereads_the_review_even_when_a_replacement_has_the_same_size_and_timestamp() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let ws = w.workspace(&project.project_id).await;
    install(&w, &ws).await?;
    let request = shown(&w, &ws, "menu", TestAnswer::DoesNotWork, "private-note")?;
    let file = w.folder(&ws.workspace_id).join(".context/review.json");
    let stamp = fs::metadata(&file).await?.modified()?;
    let replacement = file.with_extension("replacement");
    let changed = REVIEW.replace("Ouvrir", "Saisir");
    assert_eq!(changed.len(), REVIEW.len());
    fs::write(&replacement, changed).await?;
    let staged = fs::File::open(&replacement).await?.into_std().await;
    tokio::task::spawn_blocking(move || staged.set_modified(stamp)).await??;
    fs::rename(&replacement, &file).await?;
    assert_eq!(fs::metadata(&file).await?.modified()?, stamp);
    decline(&w, request.clone()).await;
    for text in [
        REVIEW.replace("other", "menu"),
        REVIEW.replace("menu", "gone"),
        r#"{"items":[{"id":"menu","title":"private-source"}"#.to_string(),
    ] {
        fs::write(&file, text).await?;
        decline(&w, request.clone()).await;
    }
    fs::remove_file(&file).await?;
    decline(&w, request.clone()).await;
    fs::write(&replacement, REVIEW).await?;
    fs::symlink(&replacement, &file).await?;
    decline(&w, request).await;
    assert!(stored(&w, &ws).await?.is_empty());
    assert!(w.registry.subscribe_host().snapshot.chats.is_empty());
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e3730_the_store_can_move_a_workspace_or_answer_before_the_stream_catches_up() -> TestResult {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let ws = w.workspace(&project.project_id).await;
    install(&w, &ws).await?;
    let request = shown(&w, &ws, "menu", TestAnswer::DoesNotWork, "private-note")?;
    let mut moved = ws.clone();
    moved.state = pb::WorkspaceState::Moving as i32;
    let mut renamed = ws.clone();
    renamed.branch.push_str("-renamed");
    let mut replaced = ws.clone();
    replaced.created_ms += 1;
    for change in [moved, renamed] {
        let store = w.store.clone();
        tokio::task::spawn_blocking(move || {
            let store = store.lock().map_err(|error| error.to_string())?;
            store.update_workspace(&change).map_err(|error| error.to_string())
        })
        .await??;
        decline(&w, request.clone()).await;
        assert!(stored(&w, &ws).await?.is_empty());
    }
    // update_workspace preserves the creation timestamp. Replace the row
    // entirely to exercise a new workspace with the old ID and branch.
    let store = w.store.clone();
    tokio::task::spawn_blocking(move || {
        let store = store.lock().map_err(|error| error.to_string())?;
        store.remove_workspace(&replaced.workspace_id).map_err(|error| error.to_string())?;
        store.insert_workspace(&replaced).map_err(|error| error.to_string())
    })
    .await??;
    decline(&w, request.clone()).await;
    assert!(stored(&w, &ws).await?.is_empty());
    let previous = TestAnswerRow {
        workspace_id: ws.workspace_id.clone(),
        item_id: "menu".into(),
        answer: TestAnswer::Works,
        note: String::new(),
        title: "Test Café".into(),
        url: "/menu".into(),
        answered_ms: request.progress_updated_ms,
        later_until_ms: 0,
    };
    let store = w.store.clone();
    let row = previous.clone();
    let restored = ws.clone();
    tokio::task::spawn_blocking(move || {
        let store = store.lock().map_err(|error| error.to_string())?;
        store.remove_workspace(&restored.workspace_id).map_err(|error| error.to_string())?;
        store.insert_workspace(&restored).map_err(|error| error.to_string())?;
        store.set_test_answer(&row).map_err(|error| error.to_string())
    })
    .await??;
    decline(&w, request).await;
    assert_eq!(stored(&w, &ws).await?, [previous]);
    assert!(w.registry.subscribe_host().snapshot.chats.is_empty());
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e3730_competing_failed_tests_only_prompt_the_last_active_chat_once() -> TestResult {
    let world = ClaudeWorld::new().await;
    let w = &world.c.w;
    let ws = &world.c.workspace;
    let quiet = world.claude_chat().await;
    let active = world.claude_chat().await;
    world.c.send(&active.chat_id, "go").await;
    world.c.turns(&active.chat_id, 1).await;
    install(w, ws).await?;
    let clipped = "x".repeat(TEST_NOTE_MAX_BYTES - 1);
    let alternate = clipped.replace('x', "y");
    let first = shown(w, ws, "menu", TestAnswer::DoesNotWork, &format!("{clipped}🛑"))?;
    let second = shown(w, ws, "menu", TestAnswer::DoesNotWork, &format!("{alternate}🛑"))?;
    let (a, b) = tokio::join!(
        w.run(Body::AnswerCurrentTest(first.clone())),
        w.run(Body::AnswerCurrentTest(second.clone()))
    );
    let note = match (a, b) {
        (Ok(Outcome::Done(_)), other) => {
            refused(other);
            clipped.as_str()
        }
        (other, Ok(Outcome::Done(_))) => {
            refused(other);
            alternate.as_str()
        }
        _ => panic!("neither answer accepted"),
    };
    decline(w, first).await;
    decline(w, second).await;
    let rows = stored(w, ws).await?;
    assert_eq!(rows.len(), 1);
    assert_eq!((rows[0].answer, rows[0].note.as_str()), (TestAnswer::DoesNotWork, note));
    let progress = published(w, &ws.workspace_id)?;
    assert_eq!(progress.tests[0].answer(), TestAnswer::DoesNotWork);
    assert_eq!(progress.tests[0].note, note);
    world.c.turns(&active.chat_id, 2).await;
    assert_eq!(world.c.listed(&quiet.chat_id).last_seq, quiet.last_seq);
    let expected = fix_prompt("Test Café", note);
    w.registry.shutdown().await;
    let prompts = tokio::task::spawn_blocking(move || world.prompts()).await?;
    assert_eq!(prompts.len(), 2, "one seed and one accepted failure");
    assert!(
        prompts[1]["content"]
            .as_array()
            .is_some_and(|blocks| blocks.iter().any(|block| block["text"] == expected))
    );
    Ok(())
}
