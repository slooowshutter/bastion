//! Only events the running engine observed. A snapshot or saved receipt cannot establish their history.
use super::{Engine, EngineError, ErrorCode, Outcome, ProjectRow, Ready, commits, failed, pb};
use crate::engine::{is_host_path, now_ms};
use crate::helpers::{field_len, lock};
use bastion_core::limits::{USAGE_REPORT_BYTES, USAGE_ROWS_MAX};
use bastion_protocol::ids::{is_valid_id, new_id};
use pb::{ReadWorkspaceActivity as Target, WorkspaceActivity as Report, WorkspaceActivityEntry as Entry, WorkspaceActivityKind as Kind};
use prost::Message;
use sha2::{Digest, Sha256};
use std::collections::{HashMap, VecDeque};
use std::sync::Mutex;

fn valid_time(ms: u64) -> bool {
    ms != 0 && i64::try_from(ms).is_ok()
}

fn checked(ask: &Target) -> Option<&pb::ReadBranchCommits> {
    let branch = ask.target.as_ref()?;
    (commits::check_target(branch).is_ok()
        && valid_time(branch.workspace_created_ms)
        && valid_time(ask.project_created_ms)
        && is_valid_id(&ask.organization_id)
        && ask.origin_sha256.len() == Sha256::output_size())
    .then_some(branch)
}

pub(crate) fn scope(workspace: &pb::Workspace, project: &ProjectRow) -> Option<Target> {
    if workspace.state != pb::WorkspaceState::Ready as i32
        || workspace.archived_ms != 0
        || workspace.moved_ms != 0
        || !workspace.move_id.is_empty()
        || !workspace.moved_to_host_id.is_empty()
        || workspace.project_id != project.project_id
        || project.chief
        || project.kind != pb::ProjectKind::Git
    {
        return None;
    }
    let origin = if is_host_path(&project.origin_url) {
        ""
    } else {
        &project.origin_url
    };
    let target = Target {
        target: Some(pb::ReadBranchCommits {
            workspace_id: workspace.workspace_id.clone(),
            project_id: workspace.project_id.clone(),
            workspace_created_ms: workspace.created_ms,
            branch: workspace.branch.clone(),
            base_branch: project.settings.base_branch.clone(),
        }),
        project_created_ms: project.created_ms,
        organization_id: project.organization_id.clone(),
        origin_sha256: Sha256::digest(origin.as_bytes()).to_vec(),
    };
    checked(&target)?;
    Some(target)
}

impl Engine {
    pub(crate) async fn read_workspace_activity(&self, ask: Target) -> Result<Report, EngineError> {
        let branch = checked(&ask).ok_or_else(|| EngineError::invalid("Choose a workspace to check its recent activity."))?;
        let changed = || {
            failed(
                ErrorCode::FailedPrecondition,
                "The workspace changed. Check its recent activity again.",
            )
        };
        let before = self.history_workspace(branch).await?;
        if scope(&before.workspace, &before.project).as_ref() != Some(&ask) {
            return Err(changed());
        }
        let report = self.inner.activity.report(&ask);
        let after = self.history_workspace(branch).await?;
        if after.project != before.project || scope(&after.workspace, &after.project).as_ref() != Some(&ask) {
            return Err(changed());
        }
        Ok(report)
    }
}

#[derive(Default)]
pub(crate) struct Recent(Mutex<History>);

#[derive(Default)]
struct History {
    published: HashMap<String, (Target, i32)>,
    rows: VecDeque<(Target, Entry)>,
    bytes: usize,
    cut: bool,
}

impl History {
    fn record(&mut self, target: Target, mut entry: Entry) {
        if !valid_time(entry.at_ms) {
            self.cut = true;
            return;
        }
        entry.event_id = new_id();
        self.bytes += target.encoded_len() + entry.encoded_len();
        self.rows.push_back((target, entry));
        while self.rows.len() > USAGE_ROWS_MAX || self.bytes > USAGE_REPORT_BYTES {
            let Some((target, entry)) = self.rows.pop_front() else { break };
            self.bytes -= target.encoded_len() + entry.encoded_len();
            self.cut = true;
        }
    }
}

impl Recent {
    pub(crate) fn forget(&self, workspace_id: &str) {
        lock(&self.0).published.remove(workspace_id);
    }

    pub(crate) fn stage(&self, target: Option<Target>, workspace_id: &str, previous: Option<i32>, current: i32, at_ms: u64) {
        let Some(target) = target.filter(|t| checked(t).is_some_and(|b| b.workspace_id == workspace_id)) else {
            return self.forget(workspace_id);
        };
        if !matches!(pb::WorkspaceStage::try_from(current), Ok(stage) if stage != pb::WorkspaceStage::Unspecified) {
            return self.forget(workspace_id);
        }
        let mut history = lock(&self.0);
        // Progress carries a workspace ID, but a different project or branch may now own it.
        let prior = history.published.insert(workspace_id.to_owned(), (target.clone(), current));
        if let Some((old, stage)) = prior
            && old == target
            && previous == Some(stage)
            && current != stage
        {
            history.record(
                target,
                Entry {
                    kind: Kind::StageChanged as i32,
                    at_ms,
                    previous: stage,
                    current,
                    ..Default::default()
                },
            );
        }
    }

    fn record(&self, ready: &Ready, entry: Entry) {
        if let Some(target) = scope(&ready.workspace, &ready.project) {
            lock(&self.0).record(target, entry);
        }
    }

    pub(super) fn pushed(&self, ready: &Ready) {
        self.record(
            ready,
            Entry {
                kind: Kind::Pushed as i32,
                at_ms: now_ms(),
                ..Default::default()
            },
        );
    }

    pub(super) fn opened(&self, ready: &Ready, request_number: u32) {
        self.record(
            ready,
            Entry {
                kind: Kind::OpenedRequest as i32,
                at_ms: now_ms(),
                request_number,
                ..Default::default()
            },
        );
    }

    pub(super) fn checked(&self, ready: &Ready, head: String) {
        self.record(
            ready,
            Entry {
                kind: Kind::CheckPassed as i32,
                at_ms: now_ms(),
                head,
                ..Default::default()
            },
        );
    }

    fn report(&self, ask: &Target) -> Report {
        // Reserve the outer command ID, result tag, maximum length delimiter and cut flag.
        let envelope = pb::CommandResult {
            command_id: new_id(),
            result: Some(Outcome::WorkspaceActivity(Report::default())),
        }
        .encoded_len()
            - prost::length_delimiter_len(0)
            + prost::length_delimiter_len(USAGE_REPORT_BYTES);
        let mut report = Report {
            target: Some(ask.clone()),
            entries: Vec::new(),
            cut: true,
        };
        let mut size = envelope + report.encoded_len();
        let history = lock(&self.0);
        report.cut = history.cut;
        for (target, entry) in history.rows.iter().rev() {
            if target == ask {
                size += field_len(entry.encoded_len());
                if size > USAGE_REPORT_BYTES {
                    report.cut = true;
                    break;
                }
                report.entries.push(entry.clone());
            }
        }
        report
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use pb::WorkspaceStage;

    fn fixture() -> (pb::Workspace, ProjectRow) {
        let project = ProjectRow {
            project_id: new_id(),
            organization_id: new_id(),
            created_ms: 1,
            kind: pb::ProjectKind::Git,
            name: String::new(),
            main_path: String::new(),
            origin_url: String::new(),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            chief: false,
        };
        let workspace = pb::Workspace {
            workspace_id: new_id(),
            project_id: project.project_id.clone(),
            branch: "work".into(),
            created_ms: 2,
            state: pb::WorkspaceState::Ready as i32,
            ..Default::default()
        };
        (workspace, project)
    }

    #[test]
    fn e4629_origin_is_the_public_value_and_invalid_targets_do_not_record() -> Result<(), &'static str> {
        let (mut workspace, mut project) = fixture();
        let original = scope(&workspace, &project).ok_or("scope")?;
        assert_eq!(original.origin_sha256, Sha256::digest(b"").to_vec());
        project.origin_url = "../local".into();
        assert_eq!(scope(&workspace, &project).as_ref(), Some(&original));
        project.origin_url = "https://example.invalid/owner/repo".into();
        assert_ne!(
            scope(&workspace, &project).ok_or("published scope")?.origin_sha256,
            original.origin_sha256
        );
        for edit in [
            |t: &mut Target| t.project_created_ms = 0,
            |t: &mut Target| t.project_created_ms = u64::MAX,
            |t: &mut Target| t.organization_id.clear(),
            |t: &mut Target| t.origin_sha256.clear(),
            |t: &mut Target| t.target = None,
        ] {
            let mut ask = original.clone();
            edit(&mut ask);
            assert!(checked(&ask).is_none());
        }
        workspace.move_id = new_id();
        assert!(scope(&workspace, &project).is_none());
        workspace.move_id.clear();
        workspace.state = pb::WorkspaceState::Archived as i32;
        assert!(scope(&workspace, &project).is_none());
        workspace.state = pb::WorkspaceState::Ready as i32;
        project.chief = true;
        assert!(scope(&workspace, &project).is_none());
        Ok(())
    }

    #[test]
    fn e4629_only_published_stage_transitions_on_one_scope_survive_and_ties_keep_observation_order() -> Result<(), &'static str> {
        let (workspace, project) = fixture();
        let id = &workspace.workspace_id;
        let target = scope(&workspace, &project).ok_or("scope")?;
        let recent = Recent::default();
        let idea = WorkspaceStage::Idea as i32;
        let building = WorkspaceStage::Building as i32;
        let publish = |previous, current| recent.stage(Some(target.clone()), id, Some(previous), current, 10);
        publish(idea, building);
        publish(building, building);
        publish(building, idea);
        publish(idea, building);
        recent.forget(id);
        publish(building, idea);
        publish(idea, -1);
        publish(idea, building);
        publish(idea, idea);
        let mut changed = target.clone();
        changed.organization_id = new_id();
        recent.stage(Some(changed.clone()), id, Some(idea), building, 10);
        publish(building, idea);
        assert!(recent.report(&changed).entries.is_empty());
        let report = recent.report(&target);
        assert!(!report.cut);
        assert_eq!(report.entries.len(), 2);
        let rows = &report.entries;
        assert_eq!((rows[0].previous, rows[0].current), (idea, building));
        assert_eq!((rows[1].previous, rows[1].current), (building, idea));
        assert!(
            rows.iter()
                .all(|row| row.kind() == Kind::StageChanged && row.at_ms == 10 && is_valid_id(&row.event_id))
        );
        assert_ne!(rows[0].event_id, rows[1].event_id);
        Ok(())
    }

    #[test]
    fn e4629_eviction_is_global_and_the_newest_rows_fit_the_complete_reply() -> Result<(), &'static str> {
        let (mut workspace, project) = fixture();
        let first = scope(&workspace, &project).ok_or("first")?;
        workspace.workspace_id = new_id();
        let second = scope(&workspace, &project).ok_or("second")?;
        let recent = Recent::default();
        let push = |at_ms| Entry {
            kind: Kind::Pushed as i32,
            at_ms,
            ..Default::default()
        };
        {
            let mut history = lock(&recent.0);
            history.record(first.clone(), push(1));
            for time in 1..=USAGE_ROWS_MAX + 1 {
                history.record(second.clone(), push(time as u64));
            }
            let counted: usize = history
                .rows
                .iter()
                .map(|(scope, row)| scope.encoded_len() + row.encoded_len())
                .sum();
            assert_eq!(history.bytes, counted);
            assert!(counted <= USAGE_REPORT_BYTES && history.rows.len() <= USAGE_ROWS_MAX);
        }
        let old = recent.report(&first);
        assert!(old.entries.is_empty() && old.cut);
        let report = recent.report(&second);
        assert!(report.cut);
        assert_eq!(report.entries.first().map(|e| e.at_ms), Some((USAGE_ROWS_MAX + 1) as u64));
        assert!(report.entries.windows(2).all(|w| w[0].at_ms == w[1].at_ms + 1));
        let packet = pb::CommandResult {
            command_id: new_id(),
            result: Some(Outcome::WorkspaceActivity(report)),
        };
        assert!(packet.encoded_len() <= USAGE_REPORT_BYTES);
        Ok(())
    }
}
