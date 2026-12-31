//! Card E1712: the progress of every workspace, kept fresh and published on
//! the `host` stream (CONTRACTS-17.md 7.6). A module of `progress.rs`.
//!
//! One loop for each engine. It computes the progress of a workspace when
//! one of its facts changes: a chat or the workspace is published
//! (`ProgressWatch::changed`), its `GitState` changes (`GitWatch::changes`,
//! 8.3), and every `GIT_STATE_INTERVAL` for every workspace: its review
//! file is looked at then (7.4 rule 2), and the time moves (a LATER that
//! ends, the Idle time). It publishes only a result that differs from the
//! one in the snapshot, at most once per `PROGRESS_EVERY` for a workspace,
//! the latest one at the end of the wait.
//!
//! Only a workspace of a git project that is not archived has a progress:
//! the facts of 7 are those of a branch and its PR, and a plain folder has
//! neither.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::time::Duration;

use bastion_core::EngineError;
use bastion_core::limits::{FOLDER_ACCESS_WAIT, GIT_STATE_INTERVAL, PROGRESS_EVERY};
use bastion_protocol::pb;
use bastion_protocol::pb::host_event::Event;
use bastion_store::ProjectRow;
use tokio::sync::Notify;
use tokio::sync::broadcast::{self, error::RecvError};
use tokio::time::{Instant, MissedTickBehavior};

use super::{Facts, Review, Stamp, has_progress_state, look_review, progress, test_items};
use crate::engine::{Engine, Inner, now_ms};

/// A loop that ended with a panic starts again, at most this often. A
/// number of this card ("at most once per minute", the lead's review).
const RESTART_EVERY: Duration = Duration::from_secs(60);

/// The workspaces whose facts changed since the loop looked.
#[derive(Default)]
struct Dirty {
    ids: HashSet<String>,
    /// Every workspace.
    all: bool,
}

/// The review file of a workspace as last read.
#[derive(Clone)]
struct Seen {
    stamp: Stamp,
    review: Review,
}

#[derive(Default)]
struct Shared {
    dirty: Mutex<Dirty>,
    wake: Notify,
    /// When the progress of each workspace was last published.
    sent: Mutex<HashMap<String, Instant>>,
    reviews: Mutex<HashMap<String, Seen>>,
    /// The workspaces whose review file is being looked at: a folder that
    /// does not answer holds one thread, never one more for each look.
    looking: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
    /// One computation and publish at a time: an older result never
    /// takes the place of a newer one.
    turn: tokio::sync::Mutex<()>,
}

/// A lock that a panic did not make useless: the data of these maps stays
/// right when a holder panicked (each change is one call).
fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Shared {
    fn review_lock(&self, id: &str) -> Arc<tokio::sync::Mutex<()>> {
        lock(&self.looking).entry(id.to_owned()).or_default().clone()
    }

    fn mark_dirty(&self, workspace_id: String) {
        lock(&self.dirty).ids.insert(workspace_id);
    }

    fn mark_all(&self) {
        // A slow read can outlive an archive and restore of the same workspace.
        lock(&self.looking).retain(|_, gate| Arc::strong_count(gate) > 1);
        lock(&self.dirty).all = true;
    }
}

/// The part of the engine that keeps the progress (`Inner::progress`).
#[derive(Default)]
pub(crate) struct ProgressWatch {
    shared: Arc<Shared>,
}

impl ProgressWatch {
    /// A fact of the workspace changed: its progress is computed again.
    pub(crate) fn changed(&self, workspace_id: &str) {
        self.shared.mark_dirty(workspace_id.to_string());
        self.shared.wake.notify_one();
    }
}

/// Starts the loop of the engine, beside it. It ends with the engine. A
/// loop that panicked starts again with a warning, at most once per
/// `RESTART_EVERY`.
pub(crate) fn start(engine: &Engine) {
    let engine_of = Arc::downgrade(&engine.inner);
    let shared = engine.inner.progress.shared.clone();
    tokio::spawn(async move {
        loop {
            let started = Instant::now();
            match tokio::spawn(run(engine_of.clone(), shared.clone())).await {
                Err(error) if error.is_panic() => {
                    tracing::warn!(%error, "the loop of the workspaces' progress panicked; it starts again");
                    tokio::time::sleep_until(started + RESTART_EVERY).await;
                    if engine_of.strong_count() == 0 {
                        return;
                    }
                    shared.mark_all();
                }
                // The engine is gone, or the runtime stops.
                _ => return,
            }
        }
    });
}

/// The next workspace whose git state changed; never with no receiver.
async fn next_change(changes: &mut Option<broadcast::Receiver<String>>) -> Result<String, RecvError> {
    match changes {
        Some(receiver) => receiver.recv().await,
        None => std::future::pending().await,
    }
}

async fn run(engine: Weak<Inner>, shared: Arc<Shared>) {
    let Some(inner) = engine.upgrade() else { return };
    let mut changes = Some(inner.git.changes());
    drop(inner);
    // Its first tick is at once: every workspace gets its progress.
    let mut every = tokio::time::interval(GIT_STATE_INTERVAL);
    every.set_missed_tick_behavior(MissedTickBehavior::Delay);
    // The workspaces whose new progress waits for `PROGRESS_EVERY`.
    let mut due: HashMap<String, Instant> = HashMap::new();
    loop {
        let soonest = due.values().min().copied();
        let mut sweep = false;
        tokio::select! {
            () = shared.wake.notified() => {}
            _ = every.tick() => {
                shared.mark_all();
                sweep = true;
            }
            changed = next_change(&mut changes) => match changed {
                Ok(workspace_id) => shared.mark_dirty(workspace_id),
                Err(RecvError::Lagged(_)) => shared.mark_all(),
                Err(RecvError::Closed) => changes = None,
            },
            () = tokio::time::sleep_until(soonest.unwrap_or_else(Instant::now)), if soonest.is_some() => {}
        }
        let Some(inner) = engine.upgrade() else { return };
        let engine = Engine { inner };
        let now = Instant::now();
        let mut ids = engine.take_dirty(&shared);
        due.retain(|workspace_id, at| {
            let come = *at <= now;
            if come {
                ids.insert(workspace_id.clone());
            }
            !come
        });
        for workspace_id in ids {
            match engine.refresh_progress(&workspace_id).await {
                Some(at) => due.insert(workspace_id, at),
                None => due.remove(&workspace_id),
            };
        }
        if sweep && let Err(error) = engine.store(|s| s.remove_answers_of_gone_workspaces()) {
            tracing::warn!(%error, "the answers of removed workspaces could not be removed");
        }
    }
}

/// The same progress, `updated_ms` aside (7.6).
fn same(old: &pb::WorkspaceProgress, new: &pb::WorkspaceProgress) -> bool {
    pb::WorkspaceProgress {
        updated_ms: 0,
        ..old.clone()
    } == pb::WorkspaceProgress {
        updated_ms: 0,
        ..new.clone()
    }
}

/// A workspace that has a progress, as the `host` snapshot has it, with its
/// chats, and its project.
type Seen3 = (pb::Workspace, Vec<pb::Chat>, ProjectRow);

impl Engine {
    /// The workspaces to look at now, taken out of `dirty`.
    fn take_dirty(&self, shared: &Shared) -> HashSet<String> {
        let dirty = std::mem::take(&mut *lock(&shared.dirty));
        let mut ids = dirty.ids;
        if dirty.all {
            // A removal can take both the workspace and its progress out of the snapshot.
            ids.extend(lock(&shared.sent).keys().cloned());
            self.registry().publish(|snapshot| {
                ids.extend(snapshot.workspaces.iter().map(|workspace| workspace.workspace_id.clone()));
                // Also those that are gone: their progress leaves the snapshot.
                ids.extend(snapshot.workspace_progress.iter().map(|progress| progress.workspace_id.clone()));
                None
            });
        }
        ids
    }

    /// The workspace, its chats and its project when it has a progress:
    /// a git workspace that is not archived. The workspace and its chats
    /// as the `host` snapshot has them.
    fn with_progress(&self, workspace_id: &str) -> Result<Option<Seen3>, EngineError> {
        let mut seen = None;
        self.registry().publish(|snapshot| {
            if let Some(workspace) = snapshot.workspaces.iter().find(|w| w.workspace_id == workspace_id) {
                let chats: Vec<pb::Chat> = snapshot
                    .chats
                    .iter()
                    .filter(|chat| chat.workspace_id == workspace_id)
                    .cloned()
                    .collect();
                seen = Some((workspace.clone(), chats));
            }
            None
        });
        let Some((workspace, chats)) = seen.filter(|(workspace, _)| has_progress_state(workspace)) else {
            return Ok(None);
        };
        let Some(project) = self.store(|s| s.project(&workspace.project_id))? else {
            return Ok(None);
        };
        Ok((project.kind == pb::ProjectKind::Git).then_some((workspace, chats, project)))
    }

    /// The facts of a workspace (7.1), or `None` when it has no progress.
    /// Its review file as last looked at (`review_of`).
    fn progress_facts(&self, workspace_id: &str) -> Result<Option<(Facts, ProjectRow)>, EngineError> {
        let Some((workspace, chats, project)) = self.with_progress(workspace_id)? else {
            return Ok(None);
        };
        let git = self.inner.git.latest(workspace_id);
        let review = lock(&self.inner.progress.shared.reviews)
            .get(workspace_id)
            .map(|seen| seen.review.clone())
            .unwrap_or_default();
        let answers = self.store(|s| s.test_answers(workspace_id))?;
        let now = now_ms();
        let facts = Facts {
            tests: test_items(&review, &answers, now),
            workspace,
            chats,
            git,
            base: project.settings.base_branch.clone(),
            now_ms: now,
        };
        Ok(Some((facts, project)))
    }

    /// Looks at the review file of a git workspace (7.4 rule 2) and gives
    /// its items. The file is read again only when it changed, with one
    /// warning in the log for each change to a file that breaks a rule. A
    /// background refresh can use the previous view. An answer must check
    /// the current file, even if a refresh started before the file changed.
    pub(crate) async fn review_of(&self, workspace_id: &str, for_answer: bool) -> Review {
        let shared = &self.inner.progress.shared;
        let deadline = Instant::now() + FOLDER_ACCESS_WAIT;
        let gate = shared.review_lock(workspace_id);
        let permit = if for_answer {
            match tokio::time::timeout_at(deadline, gate.lock_owned()).await {
                Ok(permit) => permit,
                Err(error) => {
                    tracing::warn!(%error, workspace = %workspace_id, "the current review could not be verified in time");
                    return Review::default();
                }
            }
        } else {
            let Ok(permit) = gate.try_lock_owned() else {
                // The caller publishes from the cache without blocking other workspaces.
                return Review::default();
            };
            permit
        };
        let before = lock(&shared.reviews).get(workspace_id).cloned();
        let last = || before.as_ref().map(|seen| seen.review.clone()).unwrap_or_default();
        let folder = self.paths().workspace(workspace_id);
        let seen = before.as_ref().map(|seen| seen.stamp);
        // Keep the permit through the cache write, or until a timed-out disk read actually ends.
        let look = tokio::task::spawn_blocking(move || (permit, look_review(&folder, seen)));
        let (_permit, (stamp, read)) = match tokio::time::timeout_at(deadline, look).await {
            Ok(Ok(looked)) => looked,
            Ok(Err(error)) => {
                tracing::warn!(%error, workspace = %workspace_id, "the review file of a workspace could not be looked at");
                return Review::default();
            }
            // The look goes on alone; the next one starts after it.
            Err(_) => {
                tracing::warn!(workspace = %workspace_id, "the folder .context of a workspace did not answer in time");
                return Review::default();
            }
        };
        let review = match read {
            None => return last(),
            Some(Ok(review)) => review,
            Some(Err(why)) => {
                tracing::warn!(workspace = %workspace_id, %why, "the review file of a workspace is read as no items");
                Review::default()
            }
        };
        lock(&shared.reviews).insert(
            workspace_id.to_string(),
            Seen {
                stamp,
                review: review.clone(),
            },
        );
        review
    }

    /// Computes the progress of a workspace and publishes it when it
    /// differs from the one in the snapshot, at most once per
    /// `PROGRESS_EVERY` (7.6). `Some(when)`: it differs and waits until then.
    async fn refresh_progress(&self, workspace_id: &str) -> Option<Instant> {
        let shared = self.inner.progress.shared.clone();
        // The disk first, outside `turn`: a folder that does not answer
        // holds no other workspace.
        match self.with_progress(workspace_id) {
            Ok(Some(_)) => {
                self.review_of(workspace_id, false).await;
            }
            Ok(None) => {}
            Err(error) => {
                tracing::warn!(%error, workspace = %workspace_id, "the progress of a workspace could not be computed");
                return None;
            }
        }
        let _turn = shared.turn.lock().await;
        let facts = match self.progress_facts(workspace_id) {
            Ok(facts) => facts,
            // The progress sent last stays.
            Err(error) => {
                tracing::warn!(%error, workspace = %workspace_id, "the progress of a workspace could not be computed");
                return None;
            }
        };
        let Some((facts, project)) = facts else {
            self.registry().publish(|snapshot| {
                snapshot.workspace_progress.retain(|old| old.workspace_id != workspace_id);
                None
            });
            lock(&shared.sent).remove(workspace_id);
            lock(&shared.reviews).remove(workspace_id);
            self.inner.push.forget_review(workspace_id);
            self.inner.activity.forget(workspace_id);
            return None;
        };
        let mut target = crate::review::activity::scope(&facts.workspace, &project);
        let origin = if crate::engine::is_host_path(&project.origin_url) {
            ""
        } else {
            &project.origin_url
        };
        let mut computed = progress(&facts);
        let mut observed = None;
        let due = lock(&shared.sent)
            .get(workspace_id)
            .map(|at| *at + PROGRESS_EVERY)
            .filter(|due| *due > Instant::now());
        let (mut waits, mut published) = (None, false);
        let mut review = None;
        self.registry().publish(|snapshot| {
            // Removed or archived since its facts were read.
            let mut workspaces = snapshot
                .workspaces
                .iter()
                .filter(|workspace| workspace.workspace_id == workspace_id && has_progress_state(workspace));
            let Some(live) = workspaces.next() else {
                target = None;
                self.inner.push.forget_review(workspace_id);
                snapshot.workspace_progress.retain(|old| old.workspace_id != workspace_id);
                return None;
            };
            // The registry can change while the facts are read. Do not transfer a stage to a replacement.
            let mut projects = snapshot.projects.iter().filter(|row| row.project_id == project.project_id);
            if live != &facts.workspace
                || workspaces.next().is_some()
                || !projects.next().is_some_and(|row| {
                    row.created_ms == project.created_ms
                        && row.organization_id == project.organization_id
                        && row.kind == project.kind as i32
                        && !row.chief
                        && row.origin_url == origin
                        && row.settings.as_ref().is_some_and(|settings| settings.base_branch == facts.base)
                })
                || projects.next().is_some()
            {
                target = None;
            }
            let mut prior = snapshot
                .workspace_progress
                .iter()
                .enumerate()
                .filter(|(_, old)| old.workspace_id == workspace_id);
            let old = prior.next();
            if prior.next().is_some() {
                target = None;
            }
            if let Some((_, current)) = old
                && same(current, &computed)
            {
                // The first Ready reading can match the stage already shown during creation.
                observed = Some((None, current.stage, current.updated_ms));
                return None;
            }
            if due.is_some() {
                waits = due;
                return None;
            }
            computed.updated_ms = now_ms();
            observed = Some((old.map(|(_, previous)| previous.stage), computed.stage, computed.updated_ms));
            review = self.inner.push.review_changed(snapshot, &computed);
            match old.map(|(at, _)| at) {
                Some(at) => snapshot.workspace_progress[at] = computed.clone(),
                None => snapshot.workspace_progress.push(computed.clone()),
            }
            published = true;
            Some(Event::WorkspaceProgressUpserted(computed))
        });
        if target.is_none() {
            self.inner.activity.forget(workspace_id);
        } else if let Some((previous, current, at_ms)) = observed {
            self.inner.activity.stage(target, workspace_id, previous, current, at_ms);
        }
        if let Some(review) = review {
            review.send(self);
        }
        if published {
            lock(&shared.sent).insert(workspace_id.to_string(), Instant::now());
            // Part 30 (CONTRACTS-30.md section 6): Chief's cards hear of it.
            self.chief_event(crate::chief::ChiefEvent::Progress {
                workspace_id: workspace_id.to_string(),
            });
        }
        waits
    }

    /// Publishes the progress of a workspace before it returns, after the
    /// wait of `PROGRESS_EVERY` when one was sent just before.
    pub(crate) async fn publish_progress_now(&self, workspace_id: &str) {
        while let Some(due) = self.refresh_progress(workspace_id).await {
            tokio::time::sleep_until(due).await;
        }
    }
}

#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod world;

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test(flavor = "multi_thread")]
    async fn e1712_workspace_cleanup_keeps_a_pending_review_read_exclusive() {
        let w = world::engine_world::EngineWorld::new("exit 1").await;
        let shared = &w.engine.inner.progress.shared;
        let reading = shared.review_lock("gone").lock_owned().await;
        assert!(w.engine.refresh_progress("gone").await.is_none());
        shared.mark_all();
        assert!(shared.review_lock("gone").try_lock_owned().is_err());
        drop(reading);
        shared.mark_all();
        assert!(!lock(&shared.looking).contains_key("gone"));
        w.registry.shutdown().await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e1712_answer_waits_for_the_current_review_during_a_refresh() -> Result<(), Box<dyn std::error::Error>> {
        let w = world::engine_world::EngineWorld::new("exit 1").await;
        let project = w.project("review", "").await;
        let id = w.workspace(&project.project_id).await.workspace_id;
        let shared = &w.engine.inner.progress.shared;
        let refreshing = shared.review_lock(&id).lock_owned().await;
        let folder = w.folder(&id).join(".context");
        tokio::fs::create_dir_all(&folder).await?;
        tokio::fs::write(folder.join("review.json"), r#"{"items":[{"id":"billing","title":"Billing"}]}"#).await?;
        let answer = pb::AnswerTestItem {
            workspace_id: id.clone(),
            item_id: "billing".into(),
            answer: pb::TestAnswer::Works as i32,
            ..Default::default()
        };
        let pending = w.engine.answer_test_item(&answer);
        tokio::pin!(pending);
        tokio::select! {
            biased;
            result = &mut pending => panic!("answered using the old review: {result:?}"),
            () = tokio::task::yield_now() => {}
        }
        assert!(w.engine.store(|s| s.test_answers(&id))?.is_empty());
        drop(refreshing);
        pending.await?;
        let saved = w.engine.store(|s| s.test_answers(&id))?;
        assert_eq!(saved.len(), 1);
        assert_eq!(saved[0].title, "Billing");
        assert_eq!(saved[0].answer, pb::TestAnswer::Works);
        w.registry.shutdown().await;
        Ok(())
    }
}
