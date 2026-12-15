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

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, Weak};
use std::time::Instant;

use bastion_core::EngineError;
use bastion_core::limits::{FETCH_INTERVAL, GIT_STATE_INTERVAL, PR_INTERVAL, SESSION_SUBSCRIBER_QUEUE, TOOL_TIMEOUT};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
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
    /// True while a round runs: no second one starts beside it, also when
    /// GitHub is slower than `PR_INTERVAL`, so rounds never pile up and an
    /// old one never ends after a newer one.
    running: bool,
    /// The pull request of each branch, as the last ask that worked gave it.
    by_branch: HashMap<String, pb::PullRequest>,
    /// Written under the same lock as the matching check list.
    timings: HashMap<String, Vec<pb::CheckTiming>>,
    /// Why the last ask failed. Empty: it worked.
    error: String,
}

/// What wakes the loops of one project before their next look. Only the
/// loops of that project: with every workspace watched, a wake of all would
/// multiply the runs of `git` by the number of projects.
#[derive(Default)]
struct Wakes {
    /// A fetch of the project ended, or a command pushed one of its
    /// branches: each loop looks at its git again.
    git: Notify,
    /// A round of its pull requests ended: each loop takes its pull request
    /// from the round, and runs no `git`.
    pulls: Notify,
}

pub(crate) struct GitWatch {
    /// One sender for each workspace whose loop runs: one loop each. Its
    /// value is the last state sent.
    watched: Mutex<HashMap<String, watch::Sender<pb::GitState>>>,
    /// By project ID.
    fetches: Mutex<HashMap<String, Fetched>>,
    /// By project ID.
    pulls: Mutex<HashMap<String, Asked>>,
    /// By project ID.
    wakes: Mutex<HashMap<String, Arc<Wakes>>>,
    /// The ID of each workspace whose state changed (CONTRACTS-17.md 8.3).
    changes: broadcast::Sender<String>,
    /// By workspace ID: why its git state could not be read, as last
    /// logged. The log says it once for each change, not at every look.
    failing: Mutex<HashMap<String, String>>,
    /// The workspaces whose loop a look of the engine is starting: the next
    /// look starts no second one beside a start whose git does not answer.
    starting: Mutex<HashSet<String>>,
}

impl Default for GitWatch {
    fn default() -> GitWatch {
        GitWatch {
            watched: Mutex::default(),
            fetches: Mutex::default(),
            pulls: Mutex::default(),
            wakes: Mutex::default(),
            failing: Mutex::default(),
            starting: Mutex::default(),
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

    /// The wakes of the loops of a project.
    fn wakes_of(&self, project_id: &str) -> Result<Arc<Wakes>, EngineError> {
        let mut wakes = self.wakes.lock().map_err(poisoned)?;
        Ok(wakes.entry(project_id.to_string()).or_default().clone())
    }

    fn wake_with(&self, project_id: &str, which: impl Fn(&Wakes) -> &Notify) {
        match self.wakes.lock() {
            Ok(wakes) => {
                if let Some(wakes) = wakes.get(project_id) {
                    which(wakes).notify_waiters();
                }
            }
            Err(_) => tracing::warn!(project = %project_id, "the git watch: its lock is poisoned"),
        }
    }

    /// Wakes the loops of a project, to look at their git again now.
    pub(crate) fn wake(&self, project_id: &str) {
        self.wake_with(project_id, |wakes| &wakes.git);
    }

    /// A round of the project ended: its loops take their pull requests.
    fn wake_pulls(&self, project_id: &str) {
        self.wake_with(project_id, |wakes| &wakes.pulls);
    }

    /// The pull request of a branch of a project, and why the last round
    /// failed, as the rounds and the commands left them.
    fn fill_pulls(&self, project_id: &str, state: &mut pb::GitState) -> Result<(), EngineError> {
        let asks = self.pulls.lock().map_err(poisoned)?;
        let asked = asks.get(project_id);
        state.pull_request = asked.and_then(|ask| ask.by_branch.get(&state.branch)).cloned();
        state.check_timings = asked.and_then(|ask| ask.timings.get(&state.branch)).cloned().unwrap_or_default();
        state.pr_error = asked.map(|ask| ask.error.clone()).unwrap_or_default();
        Ok(())
    }

    /// Logs why the git state of a workspace could not be read, once for
    /// each change of the cause.
    fn failed_look(&self, workspace_id: &str, error: &EngineError) {
        let cause = error.to_string();
        let new = match self.failing.lock() {
            Ok(mut failing) => failing.insert(workspace_id.to_string(), cause.clone()) != Some(cause),
            Err(_) => true,
        };
        if new {
            tracing::warn!(%error, workspace = %workspace_id, "the git state of a workspace could not be read");
        }
    }

    /// The git state of a workspace was read, or its loop ended: a next
    /// failure is logged again.
    fn looked(&self, workspace_id: &str) {
        if let Ok(mut failing) = self.failing.lock() {
            failing.remove(workspace_id);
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
        let no_origin = project.origin_url.is_empty();
        // A `git status` that fails (a worktree whose main clone moved, a
        // folder that git refuses) counts no file, as the two above count
        // nothing then, and a count of lines that fails (no merge base)
        // leaves the lines unset (CONTRACTS-22.md 3.2 rule 3): the state
        // still comes, and what git printed goes to the log only, once for
        // each change (CONTRACTS-6.md, "Error texts").
        let uncommitted = git::uncommitted(self.tools()?, &folder, &env).await;
        let lines = git::lines_changed(self.tools()?, &folder, &project.settings.base_branch, !no_origin, &env).await;
        // The first cause only: two causes that each cleared the other's
        // would be logged at every look.
        match uncommitted.as_ref().err().or(lines.as_ref().err()) {
            Some(error) => self.inner.git.failed_look(workspace_id, error),
            None => self.inner.git.looked(workspace_id),
        }
        let (lines_added, lines_removed) = lines.ok().unzip();
        let mut state = pb::GitState {
            unpushed,
            uncommitted: uncommitted.unwrap_or(0),
            lines_added,
            lines_removed,
            branch: workspace.branch,
            behind,
            ahead,
            fetched_ms: fetched.ms,
            fetch_error: fetched.error,
            no_origin,
            ..Default::default()
        };
        self.inner.git.fill_pulls(&project.project_id, &mut state)?;
        Ok(state)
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
                tracing::warn!(project = %project.name, stderr = %crate::logs::redact::hide(done.stderr.trim()), "git fetch failed");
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
    /// `PR_INTERVAL` ago or more and has ended. Only for a project with a
    /// GitHub origin whose organization has a login: no other project is
    /// ever asked for.
    fn pulls_if_old(&self, workspace_id: &str) -> Result<(), EngineError> {
        let project = self.project(&self.workspace(workspace_id)?.project_id)?;
        let Some(repo) = pulls::github_repo(&project.origin_url) else {
            return Ok(());
        };
        if self.login_of(&project.organization_id)?.is_empty() {
            return Ok(());
        }
        let (known, mut timings) = {
            let mut asks = self.inner.git.pulls.lock().map_err(poisoned)?;
            let asked = asks.entry(project.project_id.clone()).or_default();
            if asked.running || asked.started.is_some_and(|at| at.elapsed() < PR_INTERVAL) {
                return Ok(());
            }
            asked.started = Some(Instant::now());
            asked.running = true;
            // The views of the last round: a merged or closed pull request
            // keeps its own (`pulls::round_with_timings`).
            (asked.by_branch.clone(), asked.timings.clone())
        };
        let engine = self.clone();
        // Beside the loop: `gh` can take its whole time limit, and the
        // loop goes on with `behind` and `ahead`.
        tokio::spawn(async move {
            let round = async {
                // The branches whose checks and reviews are read: those of
                // every READY workspace of the project, from the store, so
                // the first round after a start reads them all, and not
                // only those of the loops that started before it. One list
                // for the whole project, never one for each workspace.
                let branches: Vec<String> = engine
                    .store(|s| s.workspaces_of(&project.project_id))?
                    .into_iter()
                    .filter(|workspace| workspace.state == pb::WorkspaceState::Ready as i32 && !workspace.branch.is_empty())
                    .map(|workspace| workspace.branch)
                    .collect();
                let env = engine.project_env(&project)?;
                let main = std::path::Path::new(&project.main_path);
                pulls::round_with_timings(engine.tools()?, main, &env, &repo, &branches, &known, &mut timings).await
            };
            let result = round.await;
            match engine.inner.git.pulls.lock() {
                Ok(mut asks) => {
                    let asked = asks.entry(project.project_id.clone()).or_default();
                    // Also after an error or a time limit: the next round may start.
                    asked.running = false;
                    match result {
                        Ok(by_branch) => {
                            asked.by_branch = by_branch;
                            asked.timings = timings;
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
                Err(_) => tracing::warn!(project = %project.name, "the git watch: its lock is poisoned"),
            }
            engine.inner.git.wake_pulls(&project.project_id);
        });
        Ok(())
    }

    /// A command pushed the branch of a workspace, or made or found its
    /// pull request: the `git:` streams show it at once, and not only
    /// after the next round. `None` changes no pull request.
    pub(crate) fn pushed(&self, project_id: &str, branch: &str, pull_request: Option<&pb::PullRequest>) {
        if pull_request.is_some() {
            self.observed_pull(project_id, branch, pull_request, Vec::new());
        } else {
            self.inner.git.wake(project_id);
        }
    }

    // A successful explicit read may also confirm the branch has no pull request.
    pub(crate) fn observed_pull(
        &self,
        project_id: &str,
        branch: &str,
        pull_request: Option<&pb::PullRequest>,
        timings: Vec<pb::CheckTiming>,
    ) {
        self.record_pull(project_id, branch, pull_request, timings, true);
    }

    pub(crate) fn record_pull(
        &self,
        project_id: &str,
        branch: &str,
        pull_request: Option<&pb::PullRequest>,
        timings: Vec<pb::CheckTiming>,
        keep_missing_review: bool,
    ) {
        let Ok(mut asks) = self.inner.git.pulls.lock() else {
            tracing::warn!(project = %project_id, "the pull request could not be saved: its lock is poisoned");
            self.inner.git.wake(project_id);
            return;
        };
        let asked = asks.entry(project_id.to_string()).or_default();
        asked.timings.remove(branch);
        if let Some(pull_request) = pull_request {
            let mut pull_request = pull_request.clone();
            // A command reads no review (`pulls::view_pull_request`): the
            // one of the last round stays until the next, for the same pull
            // request, so it does not blink away. Not `merge_state`: a push
            // changes it.
            if keep_missing_review
                && let Some(old) = asked.by_branch.get(branch)
                && old.number == pull_request.number
                && pull_request.review_decision.is_empty()
            {
                pull_request.review_decision.clone_from(&old.review_decision);
            }
            asked.by_branch.insert(branch.to_string(), pull_request);
            if !timings.is_empty() {
                asked.timings.insert(branch.to_string(), timings);
            }
        } else {
            asked.by_branch.remove(branch);
        }
        drop(asks);
        self.inner.git.wake(project_id);
    }

    /// See `Upper::watch_git`. The loop of the workspace starts here, when
    /// it has none yet: from a client, or from `watch_every_workspace`.
    pub(crate) async fn watch_git(&self, workspace_id: &str) -> Result<watch::Receiver<pb::GitState>, EngineError> {
        let project_id = self.workspace(workspace_id)?.project_id;
        let state = self.git_state(workspace_id).await?;
        let wakes = self.inner.git.wakes_of(&project_id)?;
        let mut watched = self.inner.git.watched.lock().map_err(poisoned)?;
        if let Some(sender) = watched.get(workspace_id) {
            self.send_state(workspace_id, sender, state);
            return Ok(sender.subscribe());
        }
        let (sender, receiver) = watch::channel(state);
        watched.insert(workspace_id.to_string(), sender.clone());
        self.inner.git.changed(workspace_id);
        tokio::spawn(self.clone().git_loop(workspace_id.to_string(), project_id, sender, wakes));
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
    ///
    /// A look runs `git` every `GIT_STATE_INTERVAL`, and at once after a
    /// fetch or a push of its project. The end of a round of the project
    /// only puts the new pull request into the last state, with no `git`.
    async fn git_loop(self, workspace_id: String, project_id: String, sender: watch::Sender<pb::GitState>, wakes: Arc<Wakes>) {
        'looks: loop {
            if self.registry().is_shutting_down() {
                break;
            }
            let fetched = self.fetch_if_old(&workspace_id).await;
            // Made before the look, so a fetch or a round that ends during
            // it is not missed.
            let git_woken = wakes.git.notified();
            let mut pulls_woken = std::pin::pin!(wakes.pulls.notified());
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
                // `git_state` keeps or clears the cause of a failed look.
                Ok(state) => self.send_state(&workspace_id, &sender, state),
                // Archived, moved, discarded, or no worktree: the stream ends.
                Err(error) if error.code == ErrorCode::NotFound || error.code == ErrorCode::FailedPrecondition => break,
                Err(error) => self.inner.git.failed_look(&workspace_id, &error),
            }
            let next = tokio::time::Instant::now() + GIT_STATE_INTERVAL;
            let mut git_woken = std::pin::pin!(git_woken);
            loop {
                tokio::select! {
                    () = tokio::time::sleep_until(next) => continue 'looks,
                    () = &mut git_woken => continue 'looks,
                    () = &mut pulls_woken => {
                        pulls_woken.set(wakes.pulls.notified());
                        let mut state = sender.borrow().clone();
                        match self.inner.git.fill_pulls(&project_id, &mut state) {
                            Ok(()) => self.send_state(&workspace_id, &sender, state),
                            Err(error) => tracing::warn!(%error, workspace = %workspace_id, "the pull request could not be read"),
                        }
                    }
                }
            }
        }
        self.inner.git.looked(&workspace_id);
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
    /// is gone, has no `git:` state, and no loop. The loops start one after
    /// the other, so their looks never all come at once. A start whose git
    /// does not answer (bug 7) holds the rest of this look only: the next
    /// look starts them beside it.
    async fn watch_ready(&self) {
        let workspaces = match self.store(|s| s.workspaces()) {
            Ok(workspaces) => workspaces,
            Err(error) => {
                tracing::warn!(%error, "the workspaces to watch could not be read");
                return;
            }
        };
        let ready: Vec<String> = workspaces
            .into_iter()
            .filter(|workspace| workspace.state == pb::WorkspaceState::Ready as i32)
            .map(|workspace| workspace.workspace_id)
            .collect();
        // A cause kept for a workspace that is no longer READY is said again
        // if it comes back.
        if let Ok(mut failing) = self.inner.git.failing.lock() {
            failing.retain(|id, _| ready.contains(id));
        }
        for id in ready {
            match self.inner.git.watched.lock() {
                Ok(watched) if watched.contains_key(&id) => continue,
                Ok(_) => {}
                Err(_) => {
                    tracing::warn!("the git watch: its lock is poisoned");
                    return;
                }
            }
            // A start of an earlier look still waits for its git.
            match self.inner.git.starting.lock().map(|mut starting| starting.insert(id.clone())) {
                Ok(true) => {}
                Ok(false) => continue,
                Err(_) => {
                    tracing::warn!("the git watch: its lock is poisoned");
                    return;
                }
            }
            // In a task of its own: a start that panics still leaves `starting`.
            let engine = self.clone();
            let started = tokio::spawn({
                let id = id.clone();
                async move { engine.watch_git(&id).await }
            })
            .await;
            if let Ok(mut starting) = self.inner.git.starting.lock() {
                starting.remove(&id);
            }
            match started {
                Ok(Ok(_)) => {}
                Ok(Err(error)) if error.code == ErrorCode::NotFound || error.code == ErrorCode::FailedPrecondition => {}
                Ok(Err(error)) => self.inner.git.failed_look(&id, &error),
                Err(error) => tracing::warn!(%error, workspace = %id, "the start of the git loop of a workspace panicked"),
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
            // A look that waits for a git that does not answer never delays
            // the next one.
            tokio::spawn(async move { engine.watch_ready().await });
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
        use std::collections::HashMap;
        use std::sync::Arc;
        use std::time::{Duration, Instant};

        use bastion_core::limits::PR_INTERVAL;
        use bastion_protocol::pb;
        use bastion_protocol::pb::WorkspaceState;
        use bastion_term::registry::Upper;

        use super::super::common::engine_world::{EngineWorld, PATIENCE};
        use super::super::common::{git, write};
        use crate::engine::Engine;
        use crate::git_stream::every_workspace;
        use crate::pulls;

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

            // A client gets the loop that ran before it came: the same
            // channel, and no second loop.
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
            let mut client = Upper::watch_git(&w.engine, id.clone()).await.expect("subscribe");
            assert!(client.same_channel(&kept), "the client's stream is the loop of the engine");
            assert_eq!(loops(&w.engine), 1);
            assert_eq!(*client.borrow_and_update(), state);
            w.engine.watch_ready().await;
            assert_eq!(loops(&w.engine), 1);
            let after = w
                .engine
                .inner
                .git
                .watched
                .lock()
                .expect("lock")
                .get(&id)
                .expect("its sender")
                .subscribe();
            assert!(after.same_channel(&kept), "a look of the engine keeps the loop");
            drop((kept, after));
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

        /// Part 30, live test I3001: Chief read "+0 -0" ten seconds after a
        /// turn wrote a file, because the next look was up to 30 s away. The
        /// end of a turn looks again at once.
        #[tokio::test(flavor = "multi_thread")]
        async fn i3001_unit_the_end_of_a_turn_reads_its_workspace_git_at_once() {
            let w = EngineWorld::new("exit 1").await;
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = workspace.workspace_id.clone();
            w.engine.watch_ready().await;
            latest_where(&w.engine, &id, |latest| latest.is_some_and(|state| state.fetched_ms > 0)).await;

            let folder = w.folder(&id);
            write(&folder.join("README.md"), "Hello from Chief\n");
            git(&folder, &["add", "README.md"]);
            git(&folder, &["commit", "-q", "-m", "a turn"]);
            // Well inside `GIT_STATE_INTERVAL`: only the end of the turn wakes the look.
            w.engine.chief_turn_ended("chat", &id, Some(None));
            let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
            loop {
                if w.engine.inner.git.latest(&id).is_some_and(|state| state.ahead == 1) {
                    break;
                }
                assert!(tokio::time::Instant::now() < deadline, "the turn's commit is not seen at once");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            w.registry.shutdown().await;
        }

        /// Review finding: a worktree whose `git status` fails (its `.git`
        /// names a folder that is gone, as after a move of the main clone)
        /// still gets its loop and a state with no file counted; a client
        /// gets that state, never what git printed; the log has the cause.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_a_worktree_that_git_cannot_read_still_gets_its_state() {
            let w = EngineWorld::new("exit 1").await;
            let project = w.project("alpha", "").await;
            let id = w.workspace(&project.project_id).await.workspace_id;
            write(&w.folder(&id).join(".git"), "gitdir: /nonexistent/bastion/worktree\n");
            w.engine.watch_ready().await;
            let state = w.engine.inner.git.latest(&id).expect("a state with no client");
            assert_eq!((state.uncommitted, state.ahead, state.unpushed), (0, 0, 0));
            assert!(
                w.engine.inner.git.failing.lock().expect("lock").contains_key(&id),
                "the cause goes to the log"
            );
            let client = Upper::watch_git(&w.engine, id.clone()).await.expect("a state, not git's words");
            assert_eq!(client.borrow().uncommitted, 0);
            w.registry.shutdown().await;
        }

        /// Review finding: a look starts no loop beside a start that is
        /// still on its way (its git does not answer), and starts the others.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_a_look_starts_the_others_beside_a_start_on_its_way() {
            let w = EngineWorld::new("exit 1").await;
            let project = w.project("alpha", "").await;
            let slow = w.workspace(&project.project_id).await.workspace_id;
            let other = w.workspace(&project.project_id).await.workspace_id;
            w.engine.inner.git.starting.lock().expect("lock").insert(slow.clone());
            w.engine.watch_ready().await;
            assert!(w.engine.inner.git.latest(&slow).is_none(), "no second start of it");
            assert!(w.engine.inner.git.latest(&other).is_some(), "the others start");
            // Its start ended: the next look starts it, and keeps no place.
            w.engine.inner.git.starting.lock().expect("lock").remove(&slow);
            w.engine.watch_ready().await;
            assert!(w.engine.inner.git.latest(&slow).is_some());
            assert!(w.engine.inner.git.starting.lock().expect("lock").is_empty());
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
        /// for the same pull request, and goes with another one. Not the
        /// merge state, which a push changes.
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
                    merge_state: String::new(),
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

        /// The script in the place of `gh`: each run adds one line to
        /// `gh/calls`; `pr list` waits while `gh/hold` is there, fails
        /// while `gh/fail` is there, and prints `gh/list.json`; `pr view`
        /// prints `gh/view.json`.
        const GH: &str = r#"dir="$(dirname "$0")/gh"
{ for a in "$@"; do printf '[%s]' "$a"; done; printf '\n'; } >> "$dir/calls"
case "$1-$2" in
  pr-list) while [ -e "$dir/hold" ]; do /bin/sleep 0.05; done; [ -e "$dir/fail" ] && exit 1; cat "$dir/list.json" ;;
  pr-view) cat "$dir/view.json" ;;
  *) exit 9 ;;
esac"#;

        const REVIEWED: &str = r#"{"statusCheckRollup":[{"__typename":"StatusContext","context":"ci","state":"SUCCESS",
 "targetUrl":"https://ci.example/1","startedAt":"2026-11-25T10:00:00Z"}],
 "mergeable":"MERGEABLE","reviewDecision":"APPROVED","mergeStateStatus":"CLEAN"}"#;

        fn gh_folder(top: &std::path::Path) -> std::path::PathBuf {
            let gh = top.join("gh");
            write(&gh.join("list.json"), "[]");
            write(&gh.join("view.json"), REVIEWED);
            write(&gh.join("calls"), "");
            gh
        }

        fn calls(gh: &std::path::Path) -> Vec<String> {
            std::fs::read_to_string(gh.join("calls"))
                .expect("the calls")
                .lines()
                .map(str::to_string)
                .collect()
        }

        fn listed(number: u32, branch: &str, state: &str) -> serde_json::Value {
            serde_json::json!({
                "number": number,
                "url": format!("https://github.com/acme/app/pull/{number}"),
                "state": state,
                "isDraft": state == "DRAFT",
                "headRefName": branch,
                "isCrossRepository": false,
                "updatedAt": "2026-11-25T10:00:00Z",
            })
        }

        /// The project is one of GitHub for the engine, with a login.
        fn on_github(w: &EngineWorld, project: &pb::Project) {
            let store = w.store.lock().expect("lock");
            let mut row = store.project(&project.project_id).expect("read").expect("the project");
            row.origin_url = "git@github.com:acme/app.git".into();
            store.update_project(&row).expect("update");
            let login = bastion_store::GitLoginRow {
                git_login_id: bastion_protocol::ids::new_id(),
                name: "work".into(),
                created_ms: 2_000,
            };
            store.insert_git_login(&login).expect("a login");
            let mut organization = store
                .organization(&project.organization_id)
                .expect("read")
                .expect("the organization");
            organization.git_login_id = login.git_login_id;
            store.update_organization(&organization).expect("update");
        }

        fn asked(engine: &Engine, project_id: &str) -> super::super::Asked {
            engine
                .inner
                .git
                .pulls
                .lock()
                .expect("lock")
                .get(project_id)
                .cloned()
                .unwrap_or_default()
        }

        #[tokio::test(flavor = "multi_thread")]
        async fn e4173_git_observations_keep_or_replace_checks_and_times_together() {
            let w = EngineWorld::new(GH).await;
            let gh = gh_folder(&w.top);
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = &workspace.workspace_id;
            let list = gh.join("list.json");
            let view = gh.join("view.json");
            write(&list, &serde_json::json!([listed(12, &workspace.branch, "OPEN")]).to_string());
            write(
                &view,
                r#"{"statusCheckRollup":[{"__typename":"CheckRun","name":"test","status":"IN_PROGRESS","startedAt":"2026-12-05T10:00:00Z"}]}"#,
            );
            on_github(&w, &project);
            let _stream = w.engine.watch_git(id).await.expect("watch");
            let first = latest_where(&w.engine, id, |state| state.is_some_and(|s| !s.check_timings.is_empty()))
                .await
                .expect("first round");
            assert_eq!(first.check_timings[0].started_at, "2026-12-05T10:00:00Z");
            assert!(first.check_timings[0].completed_at.is_empty());

            let round = || {
                let mut asks = w.engine.inner.git.pulls.lock().expect("lock");
                asks.entry(project.project_id.clone()).or_default().started = None;
                drop(asks);
                w.engine.pulls_if_old(id).expect("round");
            };
            write(&view, "invalid");
            round();
            let failed = latest_where(&w.engine, id, |state| state.is_some_and(|s| s.pr_error == pulls::GH_FAILED))
                .await
                .expect("failed round");
            assert_eq!(failed.pull_request, first.pull_request);
            assert_eq!(failed.check_timings, first.check_timings);

            write(&view, REVIEWED);
            round();
            let current = latest_where(&w.engine, id, |state| {
                state.is_some_and(|s| s.pr_error.is_empty() && s.check_timings.is_empty())
            })
            .await
            .expect("new round");
            assert_eq!(current.pull_request.as_ref().map(|pr| pr.checks[0].name.as_str()), Some("ci"));

            write(
                &view,
                r#"{"statusCheckRollup":[{"name":"new","status":"IN_PROGRESS","startedAt":"2026-12-05T10:04:00Z"}]}"#,
            );
            w.engine
                .refresh_pull_request(pb::RefreshPullRequest { workspace_id: id.clone() })
                .await
                .expect("refresh");
            let refreshed = w.engine.git_state(id).await.expect("git state");
            assert_eq!(refreshed.check_timings[0].started_at, "2026-12-05T10:04:00Z");
            write(
                &view,
                r#"{"statusCheckRollup":[{"name":"new","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-05T10:04:00Z","completedAt":"2026-12-05T10:05:00Z"}]}"#,
            );
            let details = w
                .engine
                .read_pull_request(pb::ReadPullRequest { workspace_id: id.clone() })
                .await
                .expect("details");
            let completed = w.engine.git_state(id).await.expect("git state");
            assert_eq!(completed.check_timings[0].completed_at, "2026-12-05T10:05:00Z");
            assert_eq!(
                details.pull_request.as_ref().map(|pr| &pr.checks),
                completed.pull_request.as_ref().map(|pr| &pr.checks)
            );

            // Even an identical command result cannot claim timing from an earlier read.
            w.engine
                .pushed(&project.project_id, &workspace.branch, details.pull_request.as_ref());
            let pushed = w.engine.git_state(id).await.expect("after command");
            assert!(pushed.check_timings.is_empty());
            write(&list, "[]");
            w.engine
                .refresh_pull_request(pb::RefreshPullRequest { workspace_id: id.clone() })
                .await
                .expect("no pull request");
            let empty = w.engine.git_state(id).await.expect("empty");
            assert!(empty.pull_request.is_none() && empty.check_timings.is_empty());
            w.registry.shutdown().await;
        }

        /// Finding of the check: no round starts beside one that runs, also
        /// when `PR_INTERVAL` passed while GitHub is slow; the end of a
        /// round, also a failed one, lets the next one start.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_a_round_never_starts_beside_one_that_runs() {
            let w = EngineWorld::new(GH).await;
            let gh = gh_folder(&w.top);
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = workspace.workspace_id.clone();
            on_github(&w, &project);
            let lists = || calls(&gh).iter().filter(|call| call.starts_with("[pr][list]")).count();
            let long_ago = || {
                let mut asks = w.engine.inner.git.pulls.lock().expect("lock");
                asks.entry(project.project_id.clone()).or_default().started = Instant::now().checked_sub(PR_INTERVAL * 2);
            };

            write(&gh.join("hold"), "");
            w.engine.pulls_if_old(&id).expect("a round");
            let deadline = tokio::time::Instant::now() + PATIENCE;
            while lists() == 0 {
                assert!(tokio::time::Instant::now() < deadline, "the round never asked");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            assert!(asked(&w.engine, &project.project_id).running);
            // `PR_INTERVAL` is over and the round still runs: no second one.
            long_ago();
            w.engine.pulls_if_old(&id).expect("no round");
            tokio::time::sleep(Duration::from_millis(300)).await;
            assert_eq!(lists(), 1);

            // It ends with an error: the next one may start.
            write(&gh.join("fail"), "");
            std::fs::remove_file(gh.join("hold")).expect("go on");
            let deadline = tokio::time::Instant::now() + PATIENCE;
            while asked(&w.engine, &project.project_id).running {
                assert!(tokio::time::Instant::now() < deadline, "the round never ended");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            assert_eq!(asked(&w.engine, &project.project_id).error, pulls::GH_FAILED);
            long_ago();
            w.engine.pulls_if_old(&id).expect("a round");
            let deadline = tokio::time::Instant::now() + PATIENCE;
            while lists() < 2 {
                assert!(tokio::time::Instant::now() < deadline, "no round after the end of the last");
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            w.registry.shutdown().await;
        }

        /// Finding of the check: the end of a round puts the pull request
        /// into the state with no `git`; a fetch or a push runs `git`.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_the_end_of_a_round_runs_no_git() {
            let w = EngineWorld::new("exit 1").await;
            let project = w.project("alpha", "").await;
            let workspace = w.workspace(&project.project_id).await;
            let id = workspace.workspace_id.clone();
            w.engine.watch_ready().await;
            latest_where(&w.engine, &id, |latest| latest.is_some_and(|state| state.fetched_ms > 0)).await;
            // Give every look a moment to end, so the wake below finds the
            // loop asleep.
            tokio::time::sleep(Duration::from_millis(300)).await;

            // A commit that only a run of `git` would count.
            let folder = w.folder(&id);
            write(&folder.join("one.txt"), "one");
            git(&folder, &["add", "one.txt"]);
            git(&folder, &["commit", "-q", "-m", "one"]);
            let twelve = pb::PullRequest {
                number: 12,
                state: pb::PullRequestState::Open as i32,
                review_decision: "APPROVED".into(),
                ..Default::default()
            };
            {
                let mut asks = w.engine.inner.git.pulls.lock().expect("lock");
                let asked = asks.entry(project.project_id.clone()).or_default();
                asked.by_branch.insert(workspace.branch.clone(), twelve.clone());
                asked.error = pulls::NO_ANSWER.to_string();
            }
            w.engine.inner.git.wake_pulls(&project.project_id);
            let state = latest_where(&w.engine, &id, |latest| latest.is_some_and(|state| state.pull_request.is_some()))
                .await
                .expect("a state");
            assert_eq!(state.pull_request, Some(twelve));
            assert_eq!(state.pr_error, pulls::NO_ANSWER);
            assert_eq!(state.ahead, 0, "no git ran for the pull request");

            w.engine.inner.git.wake(&project.project_id);
            latest_where(&w.engine, &id, |latest| latest.is_some_and(|state| state.ahead == 1)).await;
            w.registry.shutdown().await;
        }

        /// Finding of the check: the round of the loops views only open
        /// pull requests at each round, keeps the view of a merged or
        /// closed one, and answers only for the branches it was asked.
        #[tokio::test(flavor = "multi_thread")]
        async fn e1711_unit_a_round_views_open_pull_requests_and_keeps_finished_ones() {
            let dir = tempfile::tempdir().expect("temp dir");
            let top = std::fs::canonicalize(dir.path()).expect("resolve");
            let tools = super::super::common::tools(&top, GH);
            let gh = gh_folder(&top);
            let tmp = top.join("tmp");
            std::fs::create_dir_all(&tmp).expect("tmp");
            let env = super::super::common::git_env();
            let list = serde_json::json!([
                listed(12, "caracas", "OPEN"),
                listed(13, "lima", "DRAFT"),
                listed(31, "bogota", "MERGED"),
                listed(32, "quito", "CLOSED"),
                listed(40, "someone-else", "OPEN"),
            ]);
            write(&gh.join("list.json"), &list.to_string());
            let branches: Vec<String> = ["caracas", "lima", "bogota", "quito", "no-pr"].map(String::from).to_vec();
            let round = |known: HashMap<String, pb::PullRequest>| {
                let (tools, top, env, tmp, branches) = (&tools, &top, &env, &tmp, &branches);
                async move {
                    pulls::round_with_reviews(tools, top, env, "acme/app", branches, &known, tmp)
                        .await
                        .expect("a round")
                }
            };
            let view = |number: u32| {
                format!("[pr][view][{number}][--repo][acme/app][--json][statusCheckRollup,mergeable,reviewDecision,mergeStateStatus]")
            };

            // The first round views them all, and answers only for the
            // branches asked, each with its checks and its review.
            let first = round(HashMap::new()).await;
            let mut keys: Vec<&str> = first.keys().map(String::as_str).collect();
            keys.sort_unstable();
            assert_eq!(keys, ["bogota", "caracas", "lima", "quito"]);
            for pull_request in first.values() {
                assert_eq!(
                    (
                        pull_request.checks_passed,
                        pull_request.review_decision.as_str(),
                        pull_request.merge_state.as_str()
                    ),
                    (1, "APPROVED", "CLEAN"),
                    "{pull_request:?}"
                );
            }
            let seen = calls(&gh);
            assert_eq!(seen.len(), 5, "{seen:?}");
            for number in [12, 13, 31, 32] {
                assert!(seen.contains(&view(number)), "{number}: {seen:?}");
            }

            // The next round views only the open ones; a finished one keeps
            // its view.
            write(&gh.join("calls"), "");
            write(
                &gh.join("view.json"),
                r#"{"statusCheckRollup":[],"reviewDecision":"REVIEW_REQUIRED"}"#,
            );
            let second = round(first.clone()).await;
            assert_eq!(calls(&gh)[1..], [view(12), view(13)]);
            assert_eq!(second["bogota"], first["bogota"]);
            assert_eq!(second["quito"], first["quito"]);
            assert_eq!(
                (second["caracas"].checks_passed, second["caracas"].review_decision.as_str()),
                (0, "REVIEW_REQUIRED")
            );

            // A view taken while the pull request was open is taken again
            // once it is merged.
            write(&gh.join("calls"), "");
            let mut known = second.clone();
            if let Some(bogota) = known.get_mut("bogota") {
                bogota.state = pb::PullRequestState::Open as i32;
            }
            round(known).await;
            assert_eq!(calls(&gh)[1..], [view(12), view(13), view(31)]);
        }
    }
}
