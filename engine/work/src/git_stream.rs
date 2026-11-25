//! Card E31 (lead). The `git:` stream of a workspace: how far its branch
//! is behind and ahead of `origin/<base branch>` (CONTRACTS-2.md section 9).
//! Part 6 adds the commits that are not pushed and the pull request of the
//! branch (CONTRACTS-6.md 5.4): `pulls.rs` (card E44) asks GitHub.
//!
//! Part 17 (CONTRACTS-17.md 8), card E1711: the engine runs the loop of
//! every workspace that is READY by itself, from its start
//! (`watch_every_workspace`), and not only while a client watches. A client
//! that subscribes gets the same loop's states. The round also reads the
//! review of each branch, and `GitWatch::latest` and `GitWatch::changes`
//! give the states to the progress of a workspace (card E1712).

use std::collections::HashMap;
use std::sync::{Arc, Mutex, Weak};
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_core::limits::{FETCH_INTERVAL, GIT_STATE_INTERVAL, PR_INTERVAL, SESSION_SUBSCRIBER_QUEUE, TOOL_TIMEOUT};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use tokio::sync::{Notify, broadcast, watch};

use crate::engine::{Engine, Inner, failed, now_ms};
use crate::tools::run;
use crate::{git, pulls};

/// The last fetch of one project.
#[derive(Clone, Default)]
struct Fetched {
    /// When it started. A second fetch starts `FETCH_INTERVAL` later, so
    /// only one runs for a project: a fetch ends within `TOOL_TIMEOUT`.
    started: Option<Instant>,
    ms: u64,
    error: String,
}

/// The last ask for the pull requests of one project (CONTRACTS-6.md 5.4).
#[derive(Clone, Default)]
struct Asked {
    /// When it started. The next one starts `PR_INTERVAL` later.
    started: Option<Instant>,
    /// The pull request of each branch, as the last ask that worked gave it.
    by_branch: HashMap<String, pb::PullRequest>,
    /// Why the last ask failed. Empty: it worked.
    error: String,
}

pub(crate) struct GitWatch {
    /// One sender for each workspace whose loop runs: one loop each. Its
    /// value is the last state sent.
    watched: Mutex<HashMap<String, watch::Sender<pb::GitState>>>,
    /// By project ID.
    fetches: Mutex<HashMap<String, Fetched>>,
    /// By project ID.
    pulls: Mutex<HashMap<String, Asked>>,
    /// By project ID: a fetch or an ask for the pull requests of the
    /// project ended, or a command pushed one of its branches. The loops of
    /// its workspaces look again, and the loops of other projects sleep on:
    /// with every workspace watched, a wake of all would multiply the runs
    /// of `git` by the number of projects.
    wakes: Mutex<HashMap<String, Arc<Notify>>>,
    /// The ID of each workspace whose state changed (CONTRACTS-17.md 8.3).
    changes: broadcast::Sender<String>,
}

impl Default for GitWatch {
    fn default() -> GitWatch {
        GitWatch {
            watched: Mutex::default(),
            fetches: Mutex::default(),
            pulls: Mutex::default(),
            wakes: Mutex::default(),
            // A receiver that falls this far behind gets `Lagged`, and reads
            // every workspace again, as a subscriber of a `session:` stream
            // whose queue is full gets a reset.
            changes: broadcast::channel(SESSION_SUBSCRIBER_QUEUE).0,
        }
    }
}

// ponytail: E1712 calls them; until it is merged only the tests do.
#[allow(dead_code)]
impl GitWatch {
    /// Part 17 (CONTRACTS-17.md 8.3), card E1711: the last state sent for
    /// this workspace, or `None` before its first (and after its loop
    /// ended: archived, moved or removed).
    pub(crate) fn latest(&self, workspace_id: &str) -> Option<pb::GitState> {
        match self.watched.lock() {
            Ok(watched) => watched.get(workspace_id).map(|sender| sender.borrow().clone()),
            Err(_) => {
                tracing::warn!(workspace = %workspace_id, "the git watch: its lock is poisoned");
                None
            }
        }
    }

    /// Part 17 (CONTRACTS-17.md 8.3), card E1711: the ID of each workspace
    /// whose state changed, from now on: its first state, each state that
    /// differs from the one before, and the end of its loop (`latest` is
    /// `None` then).
    pub(crate) fn changes(&self) -> broadcast::Receiver<String> {
        self.changes.subscribe()
    }
}

impl GitWatch {
    fn changed(&self, workspace_id: &str) {
        // An error says only that no receiver listens: nobody to tell.
        let _ = self.changes.send(workspace_id.to_string());
    }

    /// The wake of the loops of a project.
    fn wake_of(&self, project_id: &str) -> Result<Arc<Notify>, EngineError> {
        let mut wakes = self.wakes.lock().map_err(poisoned)?;
        Ok(wakes.entry(project_id.to_string()).or_default().clone())
    }

    /// Wakes the loops of a project, to look again now.
    fn wake(&self, project_id: &str) {
        match self.wakes.lock() {
            Ok(wakes) => {
                if let Some(wake) = wakes.get(project_id) {
                    wake.notify_waiters();
                }
            }
            Err(_) => tracing::warn!(project = %project_id, "the git watch: its lock is poisoned"),
        }
    }
}

/// The three texts of `GitState.fetch_error` (CONTRACTS-6.md decision 24).
pub(crate) const FETCH_UNREACHABLE: &str = "origin could not be reached";
pub(crate) const FETCH_REFUSED: &str = "origin refused the login";
pub(crate) const FETCH_FAILED: &str = "git could not fetch";

/// Which of the three fixed texts fits what a failed `git fetch` printed.
/// Never a part of the output itself.
pub(crate) fn fetch_error_text(stderr: &str) -> &'static str {
    let text = stderr.to_lowercase();
    let has = |parts: &[&str]| parts.iter().any(|part| text.contains(part));
    if has(&[
        "authentication failed",
        "permission denied",
        "could not read username",
        "could not read password",
        "invalid credentials",
        "invalid username or password",
        "returned error: 401",
        "returned error: 403",
        "terminal prompts disabled",
    ]) {
        FETCH_REFUSED
    } else if has(&[
        "could not resolve host",
        "unable to access",
        "failed to connect",
        "connection refused",
        "connection timed out",
        "operation timed out",
        "network is unreachable",
        "no route to host",
        "could not read from remote repository",
        "does not appear to be a git repository",
        "repository not found",
        "unable to look up",
    ]) {
        FETCH_UNREACHABLE
    } else {
        FETCH_FAILED
    }
}

fn poisoned<T>(_: T) -> EngineError {
    EngineError::internal("the git watch", "its lock is poisoned")
}

impl Engine {
    /// The state of now, with no fetch.
    async fn git_state(&self, workspace_id: &str) -> Result<pb::GitState, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        // An archived workspace has no `git:` stream (CONTRACTS-6.md
        // section 2), and the stream of one that is archived now ends.
        self.not_archived(&workspace)?;
        let project = self.project(&workspace.project_id)?;
        let folder = self.paths().workspace(workspace_id);
        if project.kind != pb::ProjectKind::Git || !folder.join(".git").exists() {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace has no worktree"));
        }
        let env = self.project_env(&project)?;
        let (behind, ahead) = git::behind_ahead(self.tools()?, &folder, &project.settings.base_branch, &env).await?;
        let fetched = self
            .inner
            .git
            .fetches
            .lock()
            .map_err(poisoned)?
            .get(&project.project_id)
            .cloned()
            .unwrap_or_default();
        let unpushed = git::unpushed(self.tools()?, &folder, &workspace.branch, &project.settings.base_branch, &env).await?;
        let uncommitted = git::uncommitted(self.tools()?, &folder, &env).await?;
        let asked = self
            .inner
            .git
            .pulls
            .lock()
            .map_err(poisoned)?
            .get(&project.project_id)
            .cloned()
            .unwrap_or_default();
        Ok(pb::GitState {
            pull_request: asked.by_branch.get(&workspace.branch).cloned(),
            pr_error: asked.error,
            unpushed,
            uncommitted,
            branch: workspace.branch,
            behind,
            ahead,
            fetched_ms: fetched.ms,
            fetch_error: fetched.error,
            no_origin: project.origin_url.is_empty(),
        })
    }

    /// `git fetch origin` in the project of the workspace, when the last
    /// one started `FETCH_INTERVAL` ago or more.
    async fn fetch_if_old(&self, workspace_id: &str) -> Result<(), EngineError> {
        let project = self.project(&self.workspace(workspace_id)?.project_id)?;
        if project.origin_url.is_empty() {
            return Ok(());
        }
        {
            let mut fetches = self.inner.git.fetches.lock().map_err(poisoned)?;
            let fetch = fetches.entry(project.project_id.clone()).or_default();
            if fetch.started.is_some_and(|at| at.elapsed() < FETCH_INTERVAL) {
                return Ok(());
            }
            fetch.started = Some(Instant::now());
        }
        let mut env = self.project_env(&project)?;
        // The words of git decide which fixed text the client gets
        // (`fetch_error_text`): they must be the English ones.
        env.retain(|(name, _)| name != "LC_ALL" && name != "LANGUAGE");
        env.push(("LC_ALL".to_string(), "C".to_string()));
        let main = std::path::Path::new(&project.main_path);
        // Git locks the repository: the fetch waits behind a workspace
        // that is being made (CONTRACTS-2.md section 6).
        let line = self.line(&project.project_id);
        let turn = line.lock().await;
        let fetched = run(&self.tools()?.git, &["fetch", "origin"], main, &env, TOOL_TIMEOUT).await;
        drop(turn);
        // What git printed can hold a path of the host or a remote with a
        // token: it goes to the log only (CONTRACTS-6.md section 2, decision 24).
        let error = match fetched {
            Ok(done) if done.success() => String::new(),
            Ok(done) => {
                tracing::warn!(project = %project.name, stderr = %done.stderr.trim(), "git fetch failed");
                fetch_error_text(&done.stderr).to_string()
            }
            Err(error) => {
                tracing::warn!(%error, project = %project.name, "git fetch could not run");
                FETCH_FAILED.to_string()
            }
        };
        {
            let mut fetches = self.inner.git.fetches.lock().map_err(poisoned)?;
            let fetch = fetches.entry(project.project_id.clone()).or_default();
            // `fetched_ms` is the last fetch that worked.
            if error.is_empty() {
                fetch.ms = now_ms();
            }
            fetch.error = error;
        }
        self.inner.git.wake(&project.project_id);
        Ok(())
    }

    /// Starts one round of CONTRACTS-6.md 5.4 for the project of the
    /// workspace, beside the caller, when the last one started
    /// `PR_INTERVAL` ago or more. Only for a project with a GitHub origin
    /// whose organization has a login: no other project is ever asked for.
    fn pulls_if_old(&self, workspace_id: &str) -> Result<(), EngineError> {
        let project = self.project(&self.workspace(workspace_id)?.project_id)?;
        let Some(repo) = pulls::github_repo(&project.origin_url) else {
            return Ok(());
        };
        if self.login_of(&project.organization_id)?.is_empty() {
            return Ok(());
        }
        {
            let mut asks = self.inner.git.pulls.lock().map_err(poisoned)?;
            let asked = asks.entry(project.project_id.clone()).or_default();
            if asked.started.is_some_and(|at| at.elapsed() < PR_INTERVAL) {
                return Ok(());
            }
            asked.started = Some(Instant::now());
        }
        // The branches whose checks and reviews are read: those of the
        // watched workspaces of this project, which is every one that is
        // READY. One list and one view for each branch with a pull request,
        // for the whole project: never a list for each workspace.
        let watched: Vec<String> = self.inner.git.watched.lock().map_err(poisoned)?.keys().cloned().collect();
        let branches: Vec<String> = watched
            .iter()
            .filter_map(|id| self.workspace(id).ok())
            .filter(|workspace| workspace.project_id == project.project_id && !workspace.branch.is_empty())
            .map(|workspace| workspace.branch)
            .collect();
        let engine = self.clone();
        // Beside the loop: `gh` can take its whole time limit, and the
        // loop goes on with `behind` and `ahead`.
        tokio::spawn(async move {
            let round = async {
                let env = engine.project_env(&project)?;
                let tmp = engine.tmp_folder()?;
                let main = std::path::Path::new(&project.main_path);
                pulls::round_with_reviews(engine.tools()?, main, &env, &repo, &branches, &tmp).await
            };
            let result = round.await;
            if let Ok(mut asks) = engine.inner.git.pulls.lock() {
                let asked = asks.entry(project.project_id.clone()).or_default();
                match result {
                    Ok(by_branch) => {
                        asked.by_branch = by_branch;
                        asked.error.clear();
                    }
                    // A failed ask keeps the old state (5.4 rule 7).
                    Err(error) => {
                        tracing::warn!(%error, project = %project.name, "the pull requests of a project could not be read");
                        // Only a fixed text goes to a client.
                        asked.error = [pulls::NO_ANSWER, pulls::NOT_LOGGED_IN]
                            .into_iter()
                            .find(|text| *text == error.message)
                            .unwrap_or(pulls::GH_FAILED)
                            .to_string();
                    }
                }
            }
            engine.inner.git.wake(&project.project_id);
        });
        Ok(())
    }

    /// A command pushed the branch of a workspace, or made or found its
    /// pull request: the `git:` streams show it at once, and not only
    /// after the next round. `None` changes no pull request.
    pub(crate) fn pushed(&self, project_id: &str, branch: &str, pull_request: Option<&pb::PullRequest>) {
        if let Some(pull_request) = pull_request
            && let Ok(mut asks) = self.inner.git.pulls.lock()
        {
            let by_branch = &mut asks.entry(project_id.to_string()).or_default().by_branch;
            let mut pull_request = pull_request.clone();
            // A command reads no review (`pulls::view_pull_request`): the
            // one of the last round stays until the next, for the same pull
            // request, so the review of a workspace does not blink away.
            if let Some(old) = by_branch.get(branch)
                && old.number == pull_request.number
            {
                if pull_request.review_decision.is_empty() {
                    pull_request.review_decision.clone_from(&old.review_decision);
                }
                if pull_request.merge_state.is_empty() {
                    pull_request.merge_state.clone_from(&old.merge_state);
                }
            }
            by_branch.insert(branch.to_string(), pull_request);
        }
        self.inner.git.wake(project_id);
    }

    /// See `Upper::watch_git`. The loop of the workspace starts here, when
    /// it has none yet: from a client, or from `watch_every_workspace`.
    pub(crate) async fn watch_git(&self, workspace_id: &str) -> Result<watch::Receiver<pb::GitState>, EngineError> {
        let project_id = self.workspace(workspace_id)?.project_id;
        let state = self.git_state(workspace_id).await?;
        let wake = self.inner.git.wake_of(&project_id)?;
        let mut watched = self.inner.git.watched.lock().map_err(poisoned)?;
        if let Some(sender) = watched.get(workspace_id) {
            self.send_state(workspace_id, sender, state);
            return Ok(sender.subscribe());
        }
        let (sender, receiver) = watch::channel(state);
        watched.insert(workspace_id.to_string(), sender.clone());
        self.inner.git.changed(workspace_id);
        tokio::spawn(self.clone().git_loop(workspace_id.to_string(), sender, wake));
        Ok(receiver)
    }

    /// Sends a state that differs from the last one, and says which
    /// workspace changed (CONTRACTS-17.md 8.3).
    fn send_state(&self, workspace_id: &str, sender: &watch::Sender<pb::GitState>, state: pb::GitState) {
        if sender.send_if_modified(|old| std::mem::replace(old, state.clone()) != state) {
            self.inner.git.changed(workspace_id);
        }
    }

    /// The loop of one workspace: it runs while the workspace is not
    /// archived, moved or removed and has its worktree, also with no client
    /// (CONTRACTS-17.md 8.1), and ends at the stop of the engine. A sender
    /// with no receiver keeps its value: `latest` reads it.
    async fn git_loop(self, workspace_id: String, sender: watch::Sender<pb::GitState>, wake: Arc<Notify>) {
        loop {
            if self.registry().is_shutting_down() {
                break;
            }
            let fetched = self.fetch_if_old(&workspace_id).await;
            // Made before the look, so a round that ends during it is not
            // missed: its pull request shows at once.
            let woken = wake.notified();
            let state = match fetched {
                Ok(()) => {
                    if let Err(error) = self.pulls_if_old(&workspace_id) {
                        tracing::warn!(%error, workspace = %workspace_id, "the round of the pull requests could not start");
                    }
                    self.git_state(&workspace_id).await
                }
                Err(error) => Err(error),
            };
            match state {
                Ok(state) => self.send_state(&workspace_id, &sender, state),
                // Archived, moved, discarded, or no worktree: the stream ends.
                Err(error) if error.code == ErrorCode::NotFound || error.code == ErrorCode::FailedPrecondition => break,
                Err(error) => tracing::warn!(%error, workspace = %workspace_id, "the git state could not be read"),
            }
            tokio::select! {
                () = tokio::time::sleep(GIT_STATE_INTERVAL) => {}
                () = woken => {}
            }
        }
        // Only this loop's own sender: a loop that started after it stays.
        if let Ok(mut watched) = self.inner.git.watched.lock()
            && watched.get(&workspace_id).is_some_and(|kept| kept.same_channel(&sender))
        {
            watched.remove(&workspace_id);
            self.inner.git.changed(&workspace_id);
        }
    }

    /// One look of `watch_every_workspace`: a loop for each READY workspace
    /// that has none. A workspace of a plain folder, or one whose worktree
    /// is gone, has no `git:` state, and no loop.
    async fn watch_ready(&self) {
        let workspaces = match self.store(|s| s.workspaces()) {
            Ok(workspaces) => workspaces,
            Err(error) => {
                tracing::warn!(%error, "the workspaces to watch could not be read");
                return;
            }
        };
        for workspace in workspaces {
            if workspace.state != pb::WorkspaceState::Ready as i32 {
                continue;
            }
            let id = workspace.workspace_id;
            match self.inner.git.watched.lock() {
                Ok(watched) if watched.contains_key(&id) => continue,
                Ok(_) => {}
                Err(_) => {
                    tracing::warn!("the git watch: its lock is poisoned");
                    return;
                }
            }
            match self.watch_git(&id).await {
                Ok(_) => {}
                Err(error) if error.code == ErrorCode::NotFound || error.code == ErrorCode::FailedPrecondition => {}
                Err(error) => tracing::warn!(%error, workspace = %id, "the git loop of a workspace could not start"),
            }
        }
    }
}

/// Part 17 (CONTRACTS-17.md 8.1), card E1711: from the start of the engine,
/// the `git:` loop of every workspace that is READY, with no client. One
/// that is made or restored later gets its loop at the next look, every
/// `GIT_STATE_INTERVAL` (a client that shows it starts it at once); one
/// that is archived, moved or removed ends its loop by itself. So it needs
/// nothing from the commands that make and archive workspaces. It ends with
/// the engine.
pub(crate) fn watch_every_workspace(engine: &Engine) {
    tokio::spawn(every_workspace(Arc::downgrade(&engine.inner)));
}

async fn every_workspace(engine: Weak<Inner>) {
    loop {
        {
            let Some(inner) = engine.upgrade() else { return };
            let engine = Engine { inner };
            if engine.registry().is_shutting_down() {
                return;
            }
            engine.watch_ready().await;
        }
        tokio::time::sleep(GIT_STATE_INTERVAL).await;
    }
}

/// The worlds of the acceptance tests, for the tests of card E1711 below,
/// which read the watch itself.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a35_fetch_error_is_one_of_three_fixed_texts() {
        let refused =
            "remote: Invalid username or password.\nfatal: Authentication failed for 'https://x:ghp_secret@github.com/o/r.git/'\n";
        assert_eq!(fetch_error_text(refused), FETCH_REFUSED);
        let ssh = "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n";
        assert_eq!(fetch_error_text(ssh), FETCH_REFUSED);
        let down = "fatal: unable to access 'https://x:ghp_secret@github.com/o/r.git/': Could not resolve host: github.com\n";
        assert_eq!(fetch_error_text(down), FETCH_UNREACHABLE);
        let gone = "fatal: '/Users/someone/top/alpha.git' does not appear to be a git repository\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n";
        assert_eq!(fetch_error_text(gone), FETCH_UNREACHABLE);
        assert_eq!(fetch_error_text("error: cannot lock ref 'refs/remotes/origin/x'\n"), FETCH_FAILED);
        assert_eq!(fetch_error_text(""), FETCH_FAILED);
    }

    mod e1711 {
        use std::sync::Arc;
        use std::time::Duration;

        use pitwall_protocol::pb;
        use pitwall_protocol::pb::WorkspaceState;
        use pitwall_term::registry::Upper;

        use super::super::common::engine_world::{EngineWorld, PATIENCE};
        use super::super::common::{git, write};
        use crate::engine::Engine;
        use crate::git_stream::every_workspace;

        /// Waits until `latest` of the workspace is what `fine` accepts.
        async fn latest_where(engine: &Engine, id: &str, fine: impl Fn(Option<&pb::GitState>) -> bool) -> Option<pb::GitState> {
            let deadline = tokio::time::Instant::now() + PATIENCE;
            loop {
                let latest = engine.inner.git.latest(id);
                if fine(latest.as_ref()) {
                    return latest;
                }
                assert!(tokio::time::Instant::now() < deadline, "never: {latest:?}");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }

        fn loops(engine: &Engine) -> usize {
            engine.inner.git.watched.lock().expect("lock").len()
        }

        /// 8.1 and 8.3: a workspace made after the start gets its loop at the
        /// next look of the engine, with no client; `latest` and `changes`
        /// follow it; a client shares its loop; its archive ends it.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_latest_and_changes_follow_a_workspace_until_its_archive() {
            let w = EngineWorld::new("exit 1").await;
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = workspace.workspace_id.clone();
            let mut changes = w.engine.inner.git.changes();
            assert_eq!(w.engine.inner.git.latest(&id), None, "no state before its first look");

            // The next look of `watch_every_workspace`: no client asked.
            w.engine.watch_ready().await;
            let first = w.engine.inner.git.latest(&id).expect("a state with no client");
            assert_eq!((first.branch.as_str(), first.ahead), (workspace.branch.as_str(), 0));
            assert_eq!(changes.recv().await.expect("a change"), id, "its first state is a change");
            // Its own loop fetches the project.
            latest_where(&w.engine, &id, |latest| latest.is_some_and(|state| state.fetched_ms > 0)).await;

            // A commit, and a wake of its project: `changes` names it, and
            // `latest` has it.
            let folder = w.folder(&id);
            write(&folder.join("one.txt"), "one");
            git(&folder, &["add", "one.txt"]);
            git(&folder, &["commit", "-q", "-m", "one"]);
            while changes.try_recv().is_ok() {}
            w.engine.inner.git.wake(&project.project_id);
            assert_eq!(
                tokio::time::timeout(PATIENCE, changes.recv())
                    .await
                    .expect("in time")
                    .expect("a change"),
                id
            );
            let state = w.engine.inner.git.latest(&id).expect("a state");
            assert_eq!((state.ahead, state.unpushed), (1, 1));

            // A client gets the same loop: one sender, its channel.
            let mut client = Upper::watch_git(&w.engine, id.clone()).await.expect("subscribe");
            assert_eq!(*client.borrow_and_update(), state);
            w.engine.watch_ready().await;
            assert_eq!(loops(&w.engine), 1);
            let kept = w
                .engine
                .inner
                .git
                .watched
                .lock()
                .expect("lock")
                .get(&id)
                .expect("its sender")
                .subscribe();
            assert!(client.same_channel(&kept), "the client's stream is the loop of the engine");
            drop(kept);
            // A client that goes leaves the loop on.
            drop(client);
            w.engine.inner.git.wake(&project.project_id);
            tokio::time::sleep(Duration::from_millis(300)).await;
            assert_eq!(loops(&w.engine), 1);
            assert!(w.engine.inner.git.latest(&id).is_some());

            // Archived: the loop ends at its next look, and says so.
            let mut client = Upper::watch_git(&w.engine, id.clone()).await.expect("subscribe");
            while changes.try_recv().is_ok() {}
            w.set_state(&id, WorkspaceState::Archived);
            w.engine.inner.git.wake(&project.project_id);
            latest_where(&w.engine, &id, |latest| latest.is_none()).await;
            assert_eq!(changes.recv().await.expect("a change"), id, "its end is a change");
            assert!(
                tokio::time::timeout(PATIENCE, client.changed()).await.expect("in time").is_err(),
                "the client's stream ends"
            );
            // And no look starts it again.
            w.engine.watch_ready().await;
            assert_eq!((loops(&w.engine), w.engine.inner.git.latest(&id)), (0, None));
            w.registry.shutdown().await;
        }

        /// The loops end with the engine's stop.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_a_loop_ends_at_the_stop_of_the_engine() {
            let w = EngineWorld::new("exit 1").await;
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = workspace.workspace_id.clone();
            w.engine.watch_ready().await;
            assert!(w.engine.inner.git.latest(&id).is_some());
            w.registry.shutdown().await;
            w.engine.inner.git.wake(&project.project_id);
            latest_where(&w.engine, &id, |latest| latest.is_none()).await;
            // The looks of the engine end too, and start no loop.
            tokio::time::timeout(PATIENCE, every_workspace(Arc::downgrade(&w.engine.inner)))
                .await
                .expect("the looks end at the stop");
            assert_eq!(loops(&w.engine), 0);
        }

        /// 8.2: a command reads no review; the one of the last round stays
        /// for the same pull request, and goes with another one.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_a_push_keeps_the_review_of_the_last_round() {
            let w = EngineWorld::new("exit 1").await;
            let reviewed = pb::PullRequest {
                number: 12,
                review_decision: "CHANGES_REQUESTED".into(),
                merge_state: "BEHIND".into(),
                ..Default::default()
            };
            w.engine.pushed("p", "caracas", Some(&reviewed));
            let read = |engine: &Engine| {
                engine
                    .inner
                    .git
                    .pulls
                    .lock()
                    .expect("lock")
                    .get("p")
                    .expect("the project")
                    .by_branch["caracas"]
                    .clone()
            };
            let pushed = pb::PullRequest {
                number: 12,
                checks_passed: 1,
                ..Default::default()
            };
            w.engine.pushed("p", "caracas", Some(&pushed));
            assert_eq!(
                read(&w.engine),
                pb::PullRequest {
                    checks_passed: 1,
                    ..reviewed.clone()
                }
            );
            // A review that a command did read wins.
            let approved = pb::PullRequest {
                review_decision: "APPROVED".into(),
                merge_state: "CLEAN".into(),
                ..pushed.clone()
            };
            w.engine.pushed("p", "caracas", Some(&approved));
            assert_eq!(read(&w.engine), approved);
            // Another pull request keeps nothing of the old one.
            let thirteen = pb::PullRequest {
                number: 13,
                ..Default::default()
            };
            w.engine.pushed("p", "caracas", Some(&thirteen));
            assert_eq!(read(&w.engine), thirteen);
            w.registry.shutdown().await;
        }
    }
}
