//! Card E31 (lead). The `git:` stream of a workspace: how far its branch
//! is behind and ahead of `origin/<base branch>` (CONTRACTS-2.md section 9).

use std::collections::HashMap;
use std::sync::Mutex;
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_core::limits::{FETCH_INTERVAL, GIT_STATE_INTERVAL, TOOL_TIMEOUT};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use tokio::sync::{Notify, watch};

use crate::engine::{Engine, failed, now_ms};
use crate::git;
use crate::tools::run;

/// The last fetch of one project.
#[derive(Clone, Default)]
struct Fetched {
    /// When it started. A second fetch starts `FETCH_INTERVAL` later, so
    /// only one runs for a project: a fetch ends within `TOOL_TIMEOUT`.
    started: Option<Instant>,
    ms: u64,
    error: String,
}

#[derive(Default)]
pub(crate) struct GitWatch {
    /// One sender for each workspace that a client watches.
    watched: Mutex<HashMap<String, watch::Sender<pb::GitState>>>,
    /// By project ID.
    fetches: Mutex<HashMap<String, Fetched>>,
    /// A fetch ended: every watched workspace is looked at again.
    fetched: Notify,
}

fn poisoned<T>(_: T) -> EngineError {
    EngineError::internal("the git watch", "its lock is poisoned")
}

impl Engine {
    /// The state of now, with no fetch.
    async fn git_state(&self, workspace_id: &str) -> Result<pb::GitState, EngineError> {
        let workspace = self.workspace(workspace_id)?;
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
        Ok(pb::GitState {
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
        let env = self.project_env(&project)?;
        let main = std::path::Path::new(&project.main_path);
        // Git locks the repository: the fetch waits behind a workspace
        // that is being made (CONTRACTS-2.md section 6).
        let line = self.line(&project.project_id);
        let turn = line.lock().await;
        let fetched = run(&self.tools()?.git, &["fetch", "origin"], main, &env, TOOL_TIMEOUT).await;
        drop(turn);
        let error = match fetched {
            Ok(done) if done.success() => String::new(),
            Ok(done) => done
                .stderr
                .lines()
                .rev()
                .find(|line| !line.trim().is_empty())
                .unwrap_or("git fetch failed and printed nothing")
                .to_string(),
            Err(error) => error.to_string(),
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
                Ok(()) => self.git_state(&workspace_id).await,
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
