//! Reopen through the real engine, with a temporary Git workspace and local agents.
mod common;
mod support;

use bastion_net::version::check_command;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{self, AnswerCurrentTest, AnswerTestItem, ErrorCode, TestAnswer, command::Body};
use bastion_store::test_answers::TestAnswerRow;
use bastion_term::registry::Upper;
use bastion_work::progress::fix_prompt;
use common::claude_world::ClaudeWorld;
use common::engine_world::EngineWorld;
use tokio::fs;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

const REVIEW: &str = r#"{"items":[
    {"id":"menu","title":"Test Café","url":"/private-menu","steps":["Ouvrir","Fermer"],"expect":"Fermé"},
    {"id":"other","title":"Second"}
]}"#;
const NOTE: &str = "private-note 🛑";

async fn answer(w: &EngineWorld, ws: &pb::Workspace, id: &str, choice: TestAnswer, note: &str) {
    let body = Body::AnswerTestItem(AnswerTestItem {
        workspace_id: ws.workspace_id.clone(),
        item_id: id.into(),
        answer: choice as i32,
        note: note.into(),
    });
    assert!(matches!(w.run(body).await, Ok(Outcome::Done(_))));
}

async fn install(w: &EngineWorld, ws: &pb::Workspace, choice: TestAnswer, note: &str) -> TestResult {
    let dir = w.folder(&ws.workspace_id).join(".context");
    fs::create_dir_all(&dir).await?;
    fs::write(dir.join("review.json"), REVIEW).await?;
    answer(w, ws, "menu", choice, note).await;
    Ok(())
}

async fn answered_workspace() -> TestResult<(EngineWorld, pb::Workspace)> {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let ws = w.workspace(&project.project_id).await;
    install(&w, &ws, TestAnswer::Works, "").await?;
    Ok((w, ws))
}

fn published(w: &EngineWorld, ws: &pb::Workspace) -> TestResult<pb::WorkspaceProgress> {
    w.registry
        .host_snapshot()
        .workspace_progress
        .into_iter()
        .find(|p| p.workspace_id == ws.workspace_id)
        .ok_or_else(|| "missing workspace progress".into())
}

fn shown(w: &EngineWorld, ws: &pb::Workspace, id: &str) -> TestResult<AnswerCurrentTest> {
    let progress = published(w, ws)?;
    let item = progress.tests.into_iter().find(|item| item.id == id).ok_or("missing test")?;
    Ok(AnswerCurrentTest {
        answer: Some(AnswerTestItem {
            workspace_id: ws.workspace_id.clone(),
            item_id: id.into(),
            answer: TestAnswer::Open as i32,
            note: String::new(),
        }),
        expected_item: Some(item),
        project_id: ws.project_id.clone(),
        branch: ws.branch.clone(),
        workspace_created_ms: ws.created_ms,
        progress_updated_ms: progress.updated_ms,
    })
}

async fn in_store<T: Send + 'static>(
    w: &EngineWorld,
    run: impl FnOnce(&bastion_store::Store) -> bastion_store::Result<T> + Send + 'static,
) -> TestResult<T> {
    let store = w.store.clone();
    Ok(tokio::task::spawn_blocking(move || {
        let store = store.lock().map_err(|error| error.to_string())?;
        run(&store).map_err(|error| error.to_string())
    })
    .await??)
}

async fn rows(w: &EngineWorld, ws: &pb::Workspace) -> TestResult<Vec<TestAnswerRow>> {
    let id = ws.workspace_id.clone();
    in_store(w, move |store| store.test_answers(&id)).await
}

// Workspace creation can already have opened a terminal for the setup log.
fn terminal_ids(w: &EngineWorld) -> Vec<String> {
    let mut ids: Vec<_> = w.registry.host_snapshot().terminals.into_iter().map(|t| t.terminal_id).collect();
    ids.sort_unstable();
    ids
}

fn refused(error: &pb::Error) {
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    assert!(!error.message.is_empty());
    for private in [
        "private-note",
        "Test Café",
        "/private-menu",
        "Ouvrir",
        "private-source",
        "review.json",
    ] {
        assert!(!error.message.contains(private), "review contents leaked");
    }
}

async fn decline(w: &EngineWorld, request: AnswerCurrentTest) {
    let Err(error) = w.run(Body::ReopenCurrentTest(request)).await else {
        panic!("invalid reopen accepted");
    };
    refused(&error);
}

#[tokio::test(flavor = "multi_thread")]
async fn e4533_only_the_app_can_reopen_and_a_lost_reply_cannot_be_replayed_after_reconnecting() -> TestResult {
    let (w, ws) = answered_workspace().await?;
    answer(&w, &ws, "other", TestAnswer::Later, "").await;
    let terminals = terminal_ids(&w);
    let before = rows(&w, &ws).await?;
    assert_eq!(before.len(), 2);
    let request = shown(&w, &ws, "menu")?;
    assert_eq!(request.expected_item.as_ref().ok_or("missing test")?.answer(), TestAnswer::Works);
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::ReopenCurrentTest(request.clone())),
    };
    assert!(check_command(1, &command).is_err());
    assert!(check_command(2, &command).is_ok());
    assert!(!w.engine.beside(&command));
    let Some(Outcome::Error(error)) = w.engine.execute_from(command.clone(), &support::cli()).await.result else {
        panic!("CLI reopened a test");
    };
    refused(&error);
    assert_eq!(error.message, "Use the app.");
    let Err(error) = w.run(Body::AnswerCurrentTest(request.clone())).await else {
        panic!("the original checked answer accepted OPEN");
    };
    refused(&error);
    assert!(rows(&w, &ws).await? == before);

    // The host finished, but the connection went away before the client saw Done.
    let caller = support::app();
    let reply = w.engine.execute_from(command.clone(), &caller).await;
    w.engine.connection_closed(&caller);
    assert!(matches!(reply.result, Some(Outcome::Done(_))));
    let open = published(&w, &ws)?;
    assert_eq!(open.tests[0].answer(), TestAnswer::Open);
    assert_eq!(open.tests[0].answered_ms, 0);
    assert_eq!(open.tests[1].answer(), TestAnswer::Later);
    assert!(open.updated_ms > request.progress_updated_ms);
    let reconnected = support::device(&caller.device_id);
    let Some(Outcome::Error(error)) = w.engine.execute_from(command, &reconnected).await.result else {
        panic!("old success replayed after reconnect");
    };
    refused(&error);
    decline(&w, request).await;
    assert!(rows(&w, &ws).await? == before[1..]);
    assert!(w.registry.host_snapshot().chats.is_empty());
    assert_eq!(terminal_ids(&w), terminals);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4533_competing_reopens_clear_the_failure_note_once_and_preserve_the_original_fix_request() -> TestResult {
    let world = ClaudeWorld::new().await;
    let w = &world.c.w;
    let ws = &world.c.workspace;
    let chat = world.claude_chat().await;
    install(w, ws, TestAnswer::DoesNotWork, NOTE).await?;
    world.c.turns(&chat.chat_id, 1).await;
    answer(w, ws, "other", TestAnswer::Works, "").await;
    let terminals = terminal_ids(w);
    let before = rows(w, ws).await?;
    assert_eq!(before.len(), 2);
    let request = shown(w, ws, "menu")?;
    let mut item = request.expected_item.clone().ok_or("missing test")?;
    assert_eq!(item.answer(), TestAnswer::DoesNotWork);
    assert!(item.note == NOTE);
    let mut wrong = request.clone();
    wrong.expected_item.as_mut().ok_or("missing test")?.note.clear();
    decline(w, wrong).await;
    let mut wrong = request.clone();
    wrong.answer.as_mut().ok_or("missing answer")?.note = NOTE.into();
    decline(w, wrong).await;
    assert!(rows(w, ws).await? == before);

    // Failure answers normally survive a title or URL change with the same file timestamp.
    let mut changed = before[0].clone();
    changed.title.push_str(" old");
    let mut moved = before[0].clone();
    moved.url.push_str("-old");
    for row in [changed, moved] {
        let replacement = row.clone();
        in_store(w, move |store| store.set_test_answer(&replacement)).await?;
        decline(w, request.clone()).await;
        assert!(rows(w, ws).await?[0] == row);
    }
    let original = before[0].clone();
    in_store(w, move |store| store.set_test_answer(&original)).await?;
    let (left, right) = tokio::join!(
        w.run(Body::ReopenCurrentTest(request.clone())),
        w.run(Body::ReopenCurrentTest(request))
    );
    match (left, right) {
        (Ok(Outcome::Done(_)), Err(error)) | (Err(error), Ok(Outcome::Done(_))) => refused(&error),
        _ => panic!("exactly one reopen should succeed"),
    }
    item.answer = TestAnswer::Open as i32;
    item.note.clear();
    item.answered_ms = 0;
    assert!(published(w, ws)?.tests[0] == item);
    assert!(rows(w, ws).await? == before[1..]);
    assert_eq!(w.registry.host_snapshot().chats.len(), 1);
    assert_eq!(terminal_ids(w), terminals);
    w.registry.shutdown().await;
    let prompts = tokio::task::spawn_blocking(move || world.prompts()).await?;
    assert_eq!(prompts.len(), 1);
    let expected = fix_prompt("Test Café", NOTE);
    assert!(
        prompts[0]["content"]
            .as_array()
            .is_some_and(|blocks| blocks.iter().any(|block| block["text"] == expected))
    );
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4533_requires_the_exact_current_target_and_an_explicit_open() -> TestResult {
    let (w, ws) = answered_workspace().await?;
    decline(&w, shown(&w, &ws, "other")?).await;
    let old = shown(&w, &ws, "menu")?;
    answer(&w, &ws, "other", TestAnswer::Later, "").await;
    decline(&w, shown(&w, &ws, "other")?).await;
    let before = rows(&w, &ws).await?;
    let progress = published(&w, &ws)?;
    let current = shown(&w, &ws, "menu")?;
    assert!(old.expected_item == current.expected_item);
    assert_ne!(old.progress_updated_ms, current.progress_updated_ms);
    decline(&w, old).await;

    let changes: &[fn(&mut AnswerCurrentTest)] = &[
        |r| r.answer = None,
        |r| r.expected_item = None,
        |r| r.project_id = new_id(),
        |r| r.branch.push_str("-other"),
        |r| r.workspace_created_ms -= 1,
        |r| r.answer.get_or_insert_default().workspace_id = new_id(),
        |r| r.answer.get_or_insert_default().item_id = "other".into(),
        |r| r.expected_item.get_or_insert_default().steps.reverse(),
        |r| r.expected_item.get_or_insert_default().title = "Test Cafe\u{301}".into(),
        |r| r.expected_item.get_or_insert_default().url = "/different".into(),
        |r| r.expected_item.get_or_insert_default().expect.clear(),
        |r| r.expected_item.get_or_insert_default().answered_ms -= 1,
    ];
    for change in changes {
        let mut request = current.clone();
        change(&mut request);
        decline(&w, request).await;
    }
    for value in [
        TestAnswer::Unspecified as i32,
        TestAnswer::Works as i32,
        TestAnswer::DoesNotWork as i32,
        TestAnswer::Later as i32,
        i32::MAX,
    ] {
        let mut request = current.clone();
        request.answer.as_mut().ok_or("missing answer")?.answer = value;
        decline(&w, request).await;
    }
    assert!(published(&w, &ws)?.tests == progress.tests);
    w.registry.publish(|snapshot| {
        snapshot.workspace_progress.push(progress);
        None
    });
    decline(&w, current).await;
    assert!(rows(&w, &ws).await? == before);
    assert!(w.registry.host_snapshot().chats.is_empty());
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4533_rereads_the_real_review_and_refuses_replaced_ambiguous_missing_or_linked_files() -> TestResult {
    let (w, ws) = answered_workspace().await?;
    let request = shown(&w, &ws, "menu")?;
    let before = rows(&w, &ws).await?;
    let dir = w.folder(&ws.workspace_id).join(".context");
    let path = dir.join("review.json");
    let stamp = fs::metadata(&path).await?.modified()?;
    let staged = dir.join("replacement");
    // The cached WORKS answer still applies by title and URL. Only the steps changed.
    let changed = REVIEW.replace("Ouvrir", "Saisir");
    assert_eq!(changed.len(), REVIEW.len());
    fs::write(&staged, changed).await?;
    let file = fs::File::open(&staged).await?.into_std().await;
    tokio::task::spawn_blocking(move || file.set_modified(stamp)).await??;
    fs::rename(&staged, &path).await?;
    assert_eq!(fs::metadata(&path).await?.modified()?, stamp);
    decline(&w, request.clone()).await;
    for text in [
        REVIEW.replace("other", "menu"),
        REVIEW.replace("menu", "gone"),
        r#"{"items":[{"id":"menu","title":"private-source"}"#.to_string(),
    ] {
        fs::write(&path, text).await?;
        decline(&w, request.clone()).await;
    }
    fs::remove_file(&path).await?;
    decline(&w, request.clone()).await;
    fs::write(&staged, REVIEW).await?;
    fs::symlink(&staged, &path).await?;
    decline(&w, request.clone()).await;
    fs::remove_file(&path).await?;
    fs::rename(&staged, &path).await?;
    let moved = dir.with_file_name("other-context");
    fs::rename(&dir, &moved).await?;
    fs::symlink(&moved, &dir).await?;
    decline(&w, request).await;
    assert!(rows(&w, &ws).await? == before);
    w.registry.shutdown().await;
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e4533_the_store_can_change_before_published_progress_catches_up() -> TestResult {
    let (w, ws) = answered_workspace().await?;
    let request = shown(&w, &ws, "menu")?;
    let original = rows(&w, &ws).await?.pop().ok_or("missing answer")?;
    let mut changed = original.clone();
    changed.answered_ms -= 1;
    let replacement = changed.clone();
    in_store(&w, move |store| store.set_test_answer(&replacement)).await?;
    decline(&w, request.clone()).await;
    assert!(rows(&w, &ws).await? == [changed]);

    let mut moving = ws.clone();
    moving.state = pb::WorkspaceState::Moving as i32;
    let restored = original.clone();
    in_store(&w, move |store| {
        store.set_test_answer(&restored)?;
        store.update_workspace(&moving)
    })
    .await?;
    decline(&w, request).await;
    assert!(rows(&w, &ws).await? == [original]);
    assert!(w.registry.host_snapshot().chats.is_empty());
    w.registry.shutdown().await;
    Ok(())
}
