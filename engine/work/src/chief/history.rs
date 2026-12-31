//! Explicit, bounded reads of the local host's request graph. This module
//! cannot dispatch prompts, start a plan, or answer an owner question.
use bastion_core::{
    EngineError,
    limits::{CHIEF_READ_MAX_BYTES, CHIEF_READ_TURNS_MAX},
};
use bastion_protocol::pb::{self, ChiefLinkKind as Kind, ChiefWorkEntry as Entry};
use prost::Message;

use super::{evidence, worker_report};
use crate::engine::{Engine, now_ms};

pub(super) fn label(text: &str) -> String {
    if worker_report::local_reference(text) {
        "Private details hidden".into()
    } else {
        crate::logs::redact::hide(text)
    }
}

fn private_error(error: EngineError) -> EngineError {
    tracing::warn!(code=?error.code, "Chief history could not be verified");
    EngineError::new(error.code, "Chief work could not be verified. Refresh the selection.")
}

fn unavailable() -> EngineError {
    EngineError::new(pb::ErrorCode::FailedPrecondition, "The selected source changed.")
}

fn entry(engine: &Engine, link: &pb::ChiefWorkLink) -> Result<Entry, EngineError> {
    let mut row = Entry {
        link: Some(link.clone()),
        request_ids: engine.store(|s| s.chief_shared_requests(link))?,
        ..Default::default()
    };
    match link.kind() {
        Kind::Task => {
            let plan = engine.store(|s| s.plan(&link.plan_id))?.ok_or_else(unavailable)?;
            let lane = plan.lanes.iter().find(|l| l.lane_id == link.lane_id).ok_or_else(unavailable)?;
            let task = lane.tasks.iter().find(|t| t.task_id == link.task_id).ok_or_else(unavailable)?;
            row.workspace_id.clone_from(&lane.workspace_id);
            row.chat_id.clone_from(&lane.chat_id);
            row.title = label(&task.title);
            row.status = if !lane.waits.is_empty() && task.state() != pb::PlanTaskState::Done {
                label(&lane.waits)
            } else {
                format!("{:?}", task.state())
            };
            row.attempt = task.attempt.clone();
            row.previous = engine.store(|s| s.previous_chief_attempts(&link.plan_id, &link.task_id))?;
            for step in &lane.steps {
                if matches!(step.state(), pb::PlanStepState::Done | pb::PlanStepState::Failed) {
                    let source = match step.kind() {
                        pb::PlanStepKind::Review => "Independent review",
                        pb::PlanStepKind::OwnerTest => "Owner test",
                        _ => continue,
                    };
                    row.evidence
                        .push(evidence::observation(source, &format!("{:?}", step.state()), 0, "Lane"));
                }
            }
        }
        Kind::Action => {
            let action = engine.store(|s| s.chief_action(&link.action_id))?.ok_or_else(unavailable)?;
            // A chat title may be the first line of the private worker prompt.
            row.title = format!("Assignment {}", action.action_id);
            row.status = format!("Delivery · {:?}", action.state());
            row.workspace_id = action.workspace_id;
            row.chat_id = action.chat_id;
            row.attempt = worker_report::direct_attempt(engine, &action.action_id)?;
            row.previous = worker_report::previous_direct(engine, &action.action_id)?;
        }
        Kind::Item => {
            let item = engine
                .store(|s| {
                    if s.chief_link_current(link)? {
                        s.chief_item(&link.item_id)
                    } else {
                        Ok(None)
                    }
                })?
                .ok_or_else(unavailable)?;
            row.workspace_id.clone_from(&item.workspace_id);
            row.title = label(&item.title);
            row.status = if item.answered_ms == 0 { "Needs you" } else { "Answered" }.into();
            if item.answered_ms != 0 {
                let summary = match (item.kind(), item.choice_id.as_str()) {
                    (pb::ChiefItemKind::Result, "right") => "Accepted",
                    (pb::ChiefItemKind::Result, "wrong") => "Changes requested",
                    (pb::ChiefItemKind::Test, "works") => "Works",
                    (pb::ChiefItemKind::Test, "does_not_work") => "Does not work",
                    _ => "Answered",
                };
                row.evidence
                    .push(evidence::observation("Owner", summary, item.answered_ms, "Decision"));
            }
        }
        Kind::Question => {
            let plan = engine
                .store(|s| {
                    if s.chief_link_current(link)? {
                        s.plan(&link.plan_id)
                    } else {
                        Ok(None)
                    }
                })?
                .ok_or_else(unavailable)?;
            let item = plan.items.iter().find(|i| i.number == link.number).ok_or_else(unavailable)?;
            row.title = format!("{} · Question {}", label(&plan.title), link.number);
            row.status = if item.answer.is_empty() { "Needs you" } else { "Answered" }.into();
        }
        _ => return Err(unavailable()),
    }
    verify_workspace(engine, &row)?;
    evidence::enrich(engine, &mut row)?;
    Ok(row)
}

fn verify_workspace(engine: &Engine, row: &Entry) -> Result<(), EngineError> {
    if !row.workspace_id.is_empty() {
        let ws = engine.workspace(&row.workspace_id)?;
        if ws.archived_ms != 0
            || ws.moved_ms != 0
            || !ws.move_id.is_empty()
            || !ws.moved_to_host_id.is_empty()
            || row
                .attempt
                .as_ref()
                .is_some_and(|a| a.workspace_created_ms != 0 && a.workspace_created_ms != ws.created_ms)
        {
            return Err(unavailable());
        }
    }
    Ok(())
}

fn project(engine: &Engine, target: pb::ReadChiefWork) -> Result<(pb::ChiefWork, pb::ChiefWork), EngineError> {
    let unfiltered = target.chat_id.is_empty() && target.request_id.is_empty();
    let source = engine.store(|s| s.chief_work_page(target, now_ms()))?;
    let mut page = source.clone();
    // Reserve room for the cut flag even when the last record just fits.
    let mut cut = page.cut;
    page.cut = true;
    let mut links: Vec<_> = page
        .requests
        .iter()
        .flat_map(|r| &r.links)
        .filter(|l| l.kind() != Kind::Message && !l.unavailable)
        .cloned()
        .collect();
    if unfiltered {
        let thread = &source.target.as_ref().ok_or_else(unavailable)?.thread_id;
        links.extend(engine.store(|s| s.unlinked_chief_actions(thread))?);
    }
    for link in links {
        if page.work.iter().any(|r| r.link.as_ref() == Some(&link)) {
            continue;
        }
        if page.work.len() >= CHIEF_READ_TURNS_MAX {
            cut = true;
            break;
        }
        let mut row = match entry(engine, &link) {
            Ok(row) => row,
            Err(error) if matches!(error.code, pb::ErrorCode::NotFound | pb::ErrorCode::FailedPrecondition) => {
                for linked in page.requests.iter_mut().flat_map(|r| &mut r.links).filter(|l| **l == link) {
                    linked.unavailable = true;
                }
                continue;
            }
            Err(error) => return Err(error),
        };
        if link.kind() == Kind::Action && row.request_ids.is_empty() && row.attempt.is_none() {
            continue;
        }
        if row.request_ids.len() > CHIEF_READ_TURNS_MAX {
            row.request_ids.truncate(CHIEF_READ_TURNS_MAX);
            cut = true;
        }
        let size = page.encoded_len();
        while !row.previous.is_empty()
            && (row.previous.len() > CHIEF_READ_TURNS_MAX || size + crate::helpers::field_len(row.encoded_len()) > CHIEF_READ_MAX_BYTES)
        {
            row.previous.pop();
            cut = true;
        }
        page.work.push(row);
        if page.encoded_len() > CHIEF_READ_MAX_BYTES {
            page.work.pop();
            cut = true;
            break;
        }
    }
    while page.encoded_len() > CHIEF_READ_MAX_BYTES && !page.work.is_empty() {
        page.work.pop();
        cut = true;
    }
    if page.encoded_len() > CHIEF_READ_MAX_BYTES {
        return Err(unavailable());
    }
    page.cut = cut;
    Ok((page, source))
}

impl Engine {
    pub(crate) async fn read_chief_work(&self, target: pb::ReadChiefWork) -> Result<pb::ChiefWork, EngineError> {
        let (mut page, source) = self
            .store_blocking(move |engine| project(engine, target))
            .await
            .map_err(private_error)?;
        let mut checks = std::collections::HashMap::new();
        for index in 0..page.work.len() {
            let row = &page.work[index];
            let Some(attempt) = row.attempt.as_ref() else { continue };
            if attempt.workspace_created_ms == 0 || row.workspace_id.is_empty() {
                continue;
            }
            let key = (row.workspace_id.clone(), attempt.workspace_created_ms);
            if let std::collections::hash_map::Entry::Vacant(slot) = checks.entry(key.clone()) {
                slot.insert(evidence::local_check(self, row).await);
            }
            if let Some(Some(check)) = checks.get(&key) {
                page.work[index].evidence.push(check.clone());
                if page.encoded_len() > CHIEF_READ_MAX_BYTES {
                    page.work[index].evidence.pop();
                    page.cut = true;
                }
            }
        }
        // Git and filesystem observations can race a source replacement,
        // a transfer or a new selection. Never publish an obsolete association.
        self.store_blocking(move |engine| {
            let target = source.target.clone().ok_or_else(unavailable)?;
            let current = engine.store(|s| s.chief_work_page(target, source.checked_ms))?;
            if current != source {
                return Err(unavailable());
            }
            for row in &page.work {
                verify_workspace(engine, row)?;
            }
            Ok(page)
        })
        .await
        .map_err(private_error)
    }

    pub(crate) async fn change_chief_request(&self, mut change: pb::ChangeChiefRequest) -> Result<pb::ChiefWork, EngineError> {
        change.title = label(&change.title);
        let target = self
            .store_blocking(move |engine| engine.store(|s| s.edit_chief_request(change)))
            .await
            .map_err(private_error)?;
        self.read_chief_work(target).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn e4803_history_hides_local_paths_and_keeps_relative_evidence_labels() {
        for private in ["Export /Users/example/project.csv", "file:///tmp/project", "Output in ~/Documents"] {
            assert_eq!(label(private), "Private details hidden");
        }
        assert_eq!(label("Tests for src/reader.rs"), "Tests for src/reader.rs");
    }
}
