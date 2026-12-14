//! Review notifications describe transitions between two published views
//! of one pull request. Never treat a first snapshot as a new event.

use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::is_valid_id;
use bastion_protocol::pb::{self, LeftState, WorkspaceStage};

use super::{Delivery, PushState, send_to_phones};
use crate::engine::Engine;
use crate::progress::{AGENT_DONE, COMMITTED, MERGE, PR_OPEN, QUESTIONS};

#[derive(Clone, PartialEq, Eq)]
pub(crate) struct Review {
    workspace: String,
    created: u64,
    project: String,
    project_created: u64,
    branch: String,
    repository: String,
    number: u64,
    stage: WorkspaceStage,
    updated: u64,
}

fn unique<T>(mut matches: impl Iterator<Item = T>) -> Option<T> {
    let first = matches.next()?;
    matches.next().is_none().then_some(first)
}

impl Review {
    fn read(snapshot: &pb::HostSnapshot, progress: &pb::WorkspaceProgress) -> Option<Self> {
        use WorkspaceStage::{InReview, Merged, ReadyToMerge};
        let stage = progress.stage();
        if !matches!(stage, InReview | ReadyToMerge | Merged) || progress.updated_ms == 0 {
            return None;
        }
        let id = &progress.workspace_id;
        let space = unique(snapshot.workspaces.iter().filter(|row| row.workspace_id == *id))?;
        let project = unique(snapshot.projects.iter().filter(|row| row.project_id == space.project_id))?;
        if !is_valid_id(id)
            || !is_valid_id(&space.project_id)
            || space.branch.is_empty()
            || space.created_ms == 0
            || project.created_ms == 0
            || space.state() != pb::WorkspaceState::Ready
            || space.archived_ms != 0
            || !space.moved_to_host_id.is_empty()
            || space.moved_ms != 0
            || !space.move_id.is_empty()
            || project.kind() != pb::ProjectKind::Git
            || project.chief
            || crate::chief::level_of(space) == pb::WorkspaceLevel::ChiefSteers
        {
            return None;
        }

        let repository = crate::pulls::github_repo(&project.origin_url)?;
        let step = |name| unique(progress.left.iter().filter(|row| row.id == name));
        let opened = step(PR_OPEN)?;
        let merge = step(MERGE)?;
        if opened.state() != LeftState::Done
            || opened.url != merge.url
            || merge.state() != (if stage == Merged { LeftState::Done } else { LeftState::NotDone })
        {
            return None;
        }
        let number = opened.url.rsplit_once('/')?.1.parse::<u64>().ok()?;
        if number == 0
            || !opened
                .url
                .eq_ignore_ascii_case(&format!("https://github.com/{repository}/pull/{number}"))
        {
            return None;
        }
        if stage == ReadyToMerge {
            for id in [AGENT_DONE, COMMITTED, QUESTIONS] {
                if step(id)?.state() != LeftState::Done {
                    return None;
                }
            }
            if progress.left.iter().any(|row| row.id != MERGE && row.state() != LeftState::Done) {
                return None;
            }
        }
        Some(Self {
            workspace: id.clone(),
            created: space.created_ms,
            project: space.project_id.clone(),
            project_created: project.created_ms,
            branch: space.branch.clone(),
            repository,
            number,
            stage,
            updated: progress.updated_ms,
        })
    }

    fn follows(&self, before: &Self) -> bool {
        use WorkspaceStage::{InReview, Merged, ReadyToMerge};
        matches!(
            (before.stage, self.stage),
            (InReview, ReadyToMerge | Merged) | (ReadyToMerge, Merged)
        ) && self.updated > before.updated
            && self.number == before.number
            && self.workspace == before.workspace
            && self.created == before.created
            && self.project == before.project
            && self.project_created == before.project_created
            && self.repository == before.repository
            && self.branch == before.branch
    }

    pub(super) fn ready(&self) -> bool {
        self.stage == WorkspaceStage::ReadyToMerge
    }

    pub(super) fn thread(&self) -> String {
        let kind = if self.ready() { "ready" } else { "merged" };
        format!("review:{kind}:{}", self.workspace)
    }

    pub(super) fn payload(&self) -> String {
        let (kind, body) = if self.ready() {
            ("readyToMerge", "A pull request is ready to merge.")
        } else {
            ("merged", "A pull request was merged.")
        };
        // Informational only. No chat or approval route and no project text.
        serde_json::json!({
            "aps": { "alert": { "title": "Bastion", "body": body }, "sound": "default", "thread-id": self.thread() },
            "pw": { "v": 2, "k": kind }
        })
        .to_string()
    }

    fn current(&self, snapshot: &pb::HostSnapshot) -> bool {
        unique(snapshot.workspace_progress.iter().filter(|row| row.workspace_id == self.workspace))
            .and_then(|row| Self::read(snapshot, row))
            .as_ref()
            == Some(self)
    }

    pub(crate) fn send(self, engine: &Engine) {
        if engine.inner.apns.get().is_none() {
            return;
        }
        let engine = engine.clone();
        let now = std::time::Instant::now();
        tokio::spawn(async move {
            let Some(sender) = engine.inner.apns.get() else { return };
            let path = engine.paths().devices_file();
            let devices = match crate::helpers::blocking(move || DeviceStore::open(&path)).await {
                Ok(devices) => devices,
                Err(error) => {
                    tracing::error!(%error, "review alert could not read paired devices");
                    return;
                }
            };
            let current = || {
                let mut valid = false;
                engine.registry().publish(|snapshot| {
                    valid = self.current(snapshot);
                    None
                });
                valid
            };
            send_to_phones(
                sender,
                &engine.inner.push,
                &engine.inner.options.store,
                &devices,
                &engine.registry().host_id(),
                Delivery::Review(&self, &current),
                now,
            )
            .await;
        });
    }
}

impl PushState {
    pub(crate) fn forget_review(&self, id: &str) {
        self.inner().reviews.remove(id);
    }

    /// The previous progress has no branch field. Only a second contiguous
    /// publication for the same placement can establish a transition.
    pub(crate) fn review_changed(&self, snapshot: &pb::HostSnapshot, next: &pb::WorkspaceProgress) -> Option<Review> {
        let id = &next.workspace_id;
        let Some(review) = Review::read(snapshot, next) else {
            self.forget_review(id);
            return None;
        };
        let previous = self.inner().reviews.insert(id.clone(), review.clone())?;
        (review.follows(&previous) && previous.current(snapshot)).then_some(review)
    }
}
