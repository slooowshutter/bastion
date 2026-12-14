//! A checked answer can start an agent. The published item, current file
//! and stored answers must agree before it can have any side effects.

use std::path::Path;

use bastion_core::EngineError;
use bastion_core::limits::FOLDER_ACCESS_WAIT;
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb::{self, AnswerCurrentTest, TestAnswer};
use rustix::fs::{Mode, OFlags};

use super::{Engine, Review, ReviewError, now_ms, read_open, test_items};
use crate::helpers::{blocking, open_below, open_folder};

fn stale() -> EngineError {
    EngineError::new(
        pb::ErrorCode::FailedPrecondition,
        "The test is unavailable or changed. Review it again.",
    )
}

fn matches_workspace(row: &pb::Workspace, check: &AnswerCurrentTest) -> bool {
    row.state() == pb::WorkspaceState::Ready
        && row.project_id == check.project_id
        && row.branch == check.branch
        && row.created_ms == check.workspace_created_ms
        && row.archived_ms == 0
        && row.moved_to_host_id.is_empty()
        && row.moved_ms == 0
        && row.move_id.is_empty()
}

fn matches_item(items: &[pb::TestItem], expected: &pb::TestItem) -> bool {
    let mut same_id = items.iter().filter(|item| item.id == expected.id);
    same_id.next() == Some(expected) && same_id.next().is_none()
}

fn current_review(folder: &Path, id: &str) -> Result<Review, EngineError> {
    let root = open_folder(folder).map_err(|_| stale())?;
    let context = open_below(root, ".context", None).map_err(|_| stale())?;
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
    let file = rustix::fs::openat(context, "review.json", flags, Mode::empty()).map_err(|_| stale())?;
    let stat = rustix::fs::fstat(&file).map_err(|_| stale())?;
    read_open(file.into(), &stat, Some(id)).map_err(|error| {
        // Parser diagnostics may contain text from the owner's file.
        let cause = match error {
            ReviewError::Shape(_) => "invalid or ambiguous review",
            ReviewError::TooBig(_) => "oversized review",
            ReviewError::NotAFolder | ReviewError::NotAFile | ReviewError::Link => "invalid review path",
            ReviewError::Unreadable(_) => "unreadable review",
        };
        tracing::debug!(cause, "declined test answer");
        stale()
    })
}

impl Engine {
    fn shows_test(&self, id: &str, check: &AnswerCurrentTest, expected: &pb::TestItem) -> bool {
        let mut current = false;
        self.registry().publish(|snapshot| {
            let mut workspaces = snapshot.workspaces.iter().filter(|row| row.workspace_id == id);
            let mut progress = snapshot.workspace_progress.iter().filter(|row| row.workspace_id == id);
            current = workspaces.next().is_some_and(|row| matches_workspace(row, check))
                && workspaces.next().is_none()
                && progress
                    .next()
                    .is_some_and(|row| row.updated_ms == check.progress_updated_ms && matches_item(&row.tests, expected))
                && progress.next().is_none();
            None
        });
        current
    }

    pub(crate) async fn answer_current_test(&self, mut check: AnswerCurrentTest) -> Result<(), EngineError> {
        let answer = check.answer.take().ok_or_else(stale)?;
        let expected = check.expected_item.take().ok_or_else(stale)?;
        let given = match answer.answer() {
            given @ (TestAnswer::Works | TestAnswer::Later) if answer.note.is_empty() => given,
            TestAnswer::DoesNotWork => TestAnswer::DoesNotWork,
            _ => return Err(stale()),
        };
        let id = answer.workspace_id.clone();
        if !is_valid_id(&id)
            || !is_valid_id(&check.project_id)
            || check.branch.is_empty()
            || check.workspace_created_ms == 0
            || check.progress_updated_ms == 0
            || expected.id.is_empty()
            || expected.id != answer.item_id
            || expected.answer != TestAnswer::Open as i32
            || !self.shows_test(&id, &check, &expected)
        {
            return Err(stale());
        }

        // A timed-out blocking read can still finish. Keep writes outside it.
        let folder = self.paths().workspace(&id);
        let item_id = answer.item_id.clone();
        let review = tokio::time::timeout(FOLDER_ACCESS_WAIT, blocking(move || current_review(&folder, &item_id)))
            .await
            .map_err(|_| stale())??;
        let title = expected.title.clone();
        let note = self
            .store_blocking(move |engine| {
                let id = &answer.workspace_id;
                if !engine.shows_test(id, &check, &expected) {
                    return Err(stale());
                }
                engine
                    .store(|store| {
                        if !store.workspace(id)?.is_some_and(|row| matches_workspace(&row, &check))
                            || !store
                                .project(&check.project_id)?
                                .is_some_and(|row| row.kind == pb::ProjectKind::Git)
                        {
                            return Ok(None);
                        }
                        let current = test_items(&review, &store.test_answers(id)?, now_ms());
                        if !matches_item(&current, &expected) {
                            return Ok(None);
                        }
                        let Some(item) = review.items.iter().find(|item| item.id == expected.id) else {
                            return Ok(None);
                        };
                        Self::store_test_answer(store, &answer, given, item).map(Some)
                    })?
                    .ok_or_else(stale)
            })
            .await?;
        self.finish_test_answer(&id, given, &title, &note).await
    }
}
