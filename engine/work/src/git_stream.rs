//! Card E31 (lead). The `git:` stream of a workspace: how far its branch
//! is behind and ahead of `origin/<base branch>` (CONTRACTS-2.md section 9).
//! Part 6 adds the commits that are not pushed and the pull request of the
//! branch (CONTRACTS-6.md 5.4): `pulls.rs` (card E44) asks GitHub.

use std::collections::HashMap;
use std::sync::Mutex;
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_core::limits::{FETCH_INTERVAL, GIT_STATE_INTERVAL, PR_INTERVAL, TOOL_TIMEOUT};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use tokio::sync::{Notify, watch};

use crate::engine::{Engine, failed, now_ms};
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

#[derive(Default)]
pub(crate) struct GitWatch {
    /// One sender for each workspace that a client watches.
    watched: Mutex<HashMap<String, watch::Sender<pb::GitState>>>,
    /// By project ID.
    fetches: Mutex<HashMap<String, Fetched>>,
    /// By project ID.
    pulls: Mutex<HashMap<String, Asked>>,
    /// A fetch or an ask for the pull requests ended: every watched
    /// workspace is looked at again.
    fetched: Notify,
}

// ponytail: the stubs of S17b; E1711 builds them and E1712 calls them.
#[allow(dead_code)]
impl GitWatch {
    /// Part 17 (CONTRACTS-17.md 8.3), card E1711: the last state sent for
    /// this workspace, or `None` before its first.
    pub(crate) fn latest(&self, workspace_id: &str) -> Option<pb::GitState> {
        let _ = (self, workspace_id);
        pitwall_protocol::not_built("E1711")
    }

    /// Part 17 (CONTRACTS-17.md 8.3), card E1711: the ID of each workspace
    /// whose state changed, from now on.
    pub(crate) fn changes(&self) -> tokio::sync::broadcast::Receiver<String> {
        let _ = self;
        pitwall_protocol::not_built("E1711")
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
            let fetch = fetches.entry(project.project_id).or_default();
            // `fetched_ms` is the last fetch that worked.
            if error.is_empty() {
                fetch.ms = now_ms();
            }
            fetch.error = error;
        }
        self.inner.git.fetched.notify_waiters();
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
        // The branches whose checks are read: those of the watched
        // workspaces of this project.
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
                pulls::round(engine.tools()?, main, &env, &repo, &branches, &tmp).await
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
            engine.inner.git.fetched.notify_waiters();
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
            asks.entry(project_id.to_string())
                .or_default()
                .by_branch
                .insert(branch.to_string(), pull_request.clone());
        }
        self.inner.git.fetched.notify_waiters();
    }

    /// See `Upper::watch_git`.
    pub(crate) async fn watch_git(&self, workspace_id: &str) -> Result<watch::Receiver<pb::GitState>, EngineError> {
        let state = self.git_state(workspace_id).await?;
        let mut watched = self.inner.git.watched.lock().map_err(poisoned)?;
        if let Some(sender) = watched.get(workspace_id) {
            sender.send_if_modified(|old| std::mem::replace(old, state.clone()) != state);
            return Ok(sender.subscribe());
        }
        let (sender, receiver) = watch::channel(state);
        watched.insert(workspace_id.to_string(), sender.clone());
        tokio::spawn(self.clone().git_loop(workspace_id.to_string(), sender));
        Ok(receiver)
    }

    /// Runs while a client watches the workspace.
    async fn git_loop(self, workspace_id: String, sender: watch::Sender<pb::GitState>) {
        loop {
            let state = match self.fetch_if_old(&workspace_id).await {
                Ok(()) => {
                    if let Err(error) = self.pulls_if_old(&workspace_id) {
                        tracing::warn!(%error, workspace = %workspace_id, "the round of the pull requests could not start");
                    }
                    self.git_state(&workspace_id).await
                }
                Err(error) => Err(error),
            };
            match state {
                Ok(state) => {
                    sender.send_if_modified(|old| std::mem::replace(old, state.clone()) != state);
                }
                // The workspace was discarded: the stream ends.
                Err(error) if error.code == ErrorCode::NotFound || error.code == ErrorCode::FailedPrecondition => {
                    if let Ok(mut watched) = self.inner.git.watched.lock() {
                        watched.remove(&workspace_id);
                    }
                    return;
                }
                Err(error) => tracing::warn!(%error, workspace = %workspace_id, "the git state could not be read"),
            }
            tokio::select! {
                _ = tokio::time::sleep(GIT_STATE_INTERVAL) => continue,
                _ = self.inner.git.fetched.notified() => continue,
                _ = sender.closed() => {}
            }
            // A subscribe takes the same lock: no new watcher is lost here.
            let Ok(mut watched) = self.inner.git.watched.lock() else {
                return;
            };
            if sender.receiver_count() == 0 {
                watched.remove(&workspace_id);
                return;
            }
        }
    }
}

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
}
