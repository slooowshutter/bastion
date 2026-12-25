//! Request links are independent of plan placement and execution. Reverse indexes
//! and revisions change in the same transaction as the request they describe.
use bastion_core::limits::{CHIEF_READ_MAX_BYTES, CHIEF_READ_TURNS_MAX, CHIEF_TEXT_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{self, ChiefLinkKind as Kind, ChiefRequestEdit as Edit, ChiefWorkLink as Link};
use prost::Message;
use rusqlite::{OptionalExtension, params};
use sha2::{Digest, Sha256};

use crate::{Result, Store, StoreError};

const GENERATION: &str = "chief.work.generation";

fn invalid() -> StoreError {
    StoreError::Invalid("Choose an existing Chief source on this host.".into())
}

fn stale() -> StoreError {
    StoreError::Refused("Chief work changed. Open it again before editing.".into())
}

fn corrupt() -> StoreError {
    StoreError::Corrupt("invalid Chief history record".into())
}

fn key(id: &str) -> String {
    format!("chief.request.{id}")
}

fn index(link: &Link) -> Result<String> {
    let mut expected = Link {
        kind: link.kind,
        source_revision: link.source_revision.clone(),
        unavailable: link.unavailable,
        ..Default::default()
    };
    let name = match link.kind() {
        Kind::Message if is_valid_id(&link.chat_id) && is_valid_id(&link.prompt_id) => {
            expected.chat_id.clone_from(&link.chat_id);
            expected.prompt_id.clone_from(&link.prompt_id);
            format!("message.{}.{}", link.chat_id, link.prompt_id)
        }
        Kind::Task if is_valid_id(&link.plan_id) && is_valid_id(&link.lane_id) && is_valid_id(&link.task_id) => {
            expected.plan_id.clone_from(&link.plan_id);
            expected.lane_id.clone_from(&link.lane_id);
            expected.task_id.clone_from(&link.task_id);
            format!("task.{}.{}.{}", link.plan_id, link.lane_id, link.task_id)
        }
        Kind::Action if is_valid_id(&link.action_id) => {
            expected.action_id.clone_from(&link.action_id);
            format!("action.{}", link.action_id)
        }
        Kind::Item if is_valid_id(&link.item_id) => {
            expected.item_id.clone_from(&link.item_id);
            format!("item.{}", link.item_id)
        }
        Kind::Question if is_valid_id(&link.plan_id) && link.number > 0 => {
            expected.plan_id.clone_from(&link.plan_id);
            expected.number = link.number;
            format!("question.{}.{}", link.plan_id, link.number)
        }
        _ => return Err(invalid()),
    };
    if &expected != link {
        return Err(invalid());
    }
    Ok(format!("chief.link.{name}."))
}

fn revision(message: &impl Message) -> Vec<u8> {
    Sha256::digest(message.encode_to_vec()).to_vec()
}

impl Store {
    fn chief_put(&self, name: &str, value: &impl Message) -> Result<()> {
        self.conn().execute(
            "INSERT OR REPLACE INTO engine(key,value) VALUES(?1,hex(?2))",
            params![name, value.encode_to_vec()],
        )?;
        Ok(())
    }

    fn chief_request(&self, id: &str) -> Result<pb::ChiefRequest> {
        let bytes: Vec<u8> = self
            .conn()
            .query_row("SELECT unhex(value) FROM engine WHERE key=?1", [key(id)], |row| row.get(0))
            .optional()?
            .ok_or_else(stale)?;
        let request = pb::ChiefRequest::decode(bytes.as_slice()).map_err(|_| corrupt())?;
        if request.request_id != id
            || !is_valid_id(id)
            || request.revision.is_empty()
            || request.links.is_empty()
            || request.title.trim().is_empty()
        {
            return Err(corrupt());
        }
        Ok(request)
    }

    fn chief_thread_exists(&self, id: &str) -> Result<bool> {
        if !is_valid_id(id) {
            return Ok(false);
        }
        let Some(chat) = self.chat(id)? else { return Ok(false) };
        let Some(workspace) = self.workspace(&chat.workspace_id)? else {
            return Ok(false);
        };
        Ok(workspace.archived_ms == 0
            && workspace.moved_ms == 0
            && workspace.move_id.is_empty()
            && workspace.moved_to_host_id.is_empty()
            && self.project(&workspace.project_id)?.is_some_and(|p| p.chief))
    }

    // Answers can change without replacing the question. A replacement with
    // the same ID and timestamp still has a different open body.
    fn chief_source(&self, link: &Link) -> Result<Option<Vec<u8>>> {
        let current = match link.kind() {
            Kind::Message => {
                if !self.chief_thread_exists(&link.chat_id)?
                    || !self
                        .chat_prompt(&link.chat_id, &link.prompt_id)?
                        .is_some_and(|p| p.state == pb::PromptState::Delivered && p.author.is_empty())
                {
                    return Ok(None);
                }
                Vec::new()
            }
            Kind::Action => {
                let Some(action) = self.chief_action(&link.action_id)? else {
                    return Ok(None);
                };
                if !self.chief_thread_exists(&action.thread_id)? || action.kind() == pb::ChiefActionKind::StopChat {
                    return Ok(None);
                }
                Vec::new()
            }
            Kind::Task | Kind::Question => {
                let Some(plan) = self.plan(&link.plan_id)? else { return Ok(None) };
                if !self.chief_thread_exists(&plan.thread_id)? {
                    return Ok(None);
                }
                if link.kind() == Kind::Question {
                    let Some(mut item) = plan
                        .items
                        .into_iter()
                        .find(|i| i.number == link.number && i.kind() == pb::PlanItemKind::QuestionForOwner)
                    else {
                        return Ok(None);
                    };
                    item.answer.clear();
                    revision(&item)
                } else {
                    if !plan
                        .lanes
                        .iter()
                        .any(|lane| lane.lane_id == link.lane_id && lane.tasks.iter().any(|t| t.task_id == link.task_id))
                    {
                        return Ok(None);
                    }
                    Vec::new()
                }
            }
            Kind::Item => {
                let Some(mut item) = self.chief_item(&link.item_id)? else {
                    return Ok(None);
                };
                if !self.chief_thread_exists(&item.thread_id)? {
                    return Ok(None);
                }
                item.choice_id.clear();
                item.note.clear();
                item.answered_ms = 0;
                revision(&item)
            }
            Kind::Unspecified => return Err(invalid()),
        };
        Ok(Some(current))
    }

    pub fn chief_link_current(&self, link: &Link) -> Result<bool> {
        Ok(self.chief_source(link)?.as_ref() == Some(&link.source_revision))
    }

    fn chief_selection(&self, target: &pb::ReadChiefWork) -> Result<(String, Vec<u8>)> {
        if !self.chief_thread_exists(&target.thread_id)? {
            return Err(invalid());
        }
        let prefix = if !target.chat_id.is_empty() || !target.prompt_id.is_empty() {
            if !target.request_id.is_empty() {
                return Err(invalid());
            }
            let link = Link {
                kind: Kind::Message as i32,
                chat_id: target.chat_id.clone(),
                prompt_id: target.prompt_id.clone(),
                ..Default::default()
            };
            let prefix = index(&link)?;
            if self.chief_source(&link)?.is_none() {
                return Err(invalid());
            }
            prefix
        } else if target.request_id.is_empty() {
            format!("chief.thread.{}.", target.thread_id)
        } else if is_valid_id(&target.request_id) {
            key(&target.request_id)
        } else {
            return Err(invalid());
        };
        let mut digest = Sha256::new();
        digest.update(target.encode_to_vec());
        digest.update(self.engine_value(GENERATION)?.unwrap_or_default());
        Ok((prefix, digest.finalize().to_vec()))
    }

    fn chief_ids(&self, prefix: &str) -> Result<Vec<String>> {
        let mut query = self
            .conn()
            .prepare("SELECT value FROM engine WHERE key GLOB ?1 ORDER BY rowid DESC LIMIT ?2")?;
        let rows = query.query_map(params![format!("{prefix}*"), (CHIEF_READ_TURNS_MAX + 1) as i64], |row| row.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn chief_shared_requests(&self, link: &Link) -> Result<Vec<String>> {
        let mut ids = Vec::new();
        for id in self.chief_ids(&index(link)?)? {
            let request = self.chief_request(&id)?;
            if self.chief_thread_exists(&request.thread_id)? && request.links.contains(link) {
                ids.push(id);
            }
        }
        Ok(ids)
    }

    // The action body holds the responsible thread. Decode one row at a time
    // and return only IDs of delivered work with a reporting marker.
    pub fn unlinked_chief_actions(&self, thread: &str) -> Result<Vec<Link>> {
        if !self.chief_thread_exists(thread)? {
            return Err(invalid());
        }
        let mut query = self.conn().prepare(
            "SELECT a.body FROM chief_action a JOIN engine e ON e.key='chief.attempt.' || a.action_id
             WHERE a.state=?1 ORDER BY a.created_ms DESC, a.action_id DESC",
        )?;
        let mut rows = query.query([pb::ChiefActionState::Done as i32])?;
        let mut links = Vec::new();
        while let Some(row) = rows.next()? {
            let action = pb::ChiefAction::decode(row.get_ref(0)?.as_blob().map_err(|_| corrupt())?).map_err(|_| corrupt())?;
            if action.thread_id != thread || action.kind() == pb::ChiefActionKind::StopChat {
                continue;
            }
            let link = Link {
                kind: Kind::Action as i32,
                action_id: action.action_id,
                ..Default::default()
            };
            if self.chief_ids(&index(&link)?)?.is_empty() {
                links.push(link);
                if links.len() > CHIEF_READ_TURNS_MAX {
                    break;
                }
            }
        }
        Ok(links)
    }

    pub fn chief_work_page(&self, target: pb::ReadChiefWork, now: u64) -> Result<pb::ChiefWork> {
        let (prefix, selection_revision) = self.chief_selection(&target)?;
        let ids = if target.request_id.is_empty() {
            self.chief_ids(&prefix)?
        } else {
            vec![target.request_id.clone()]
        };
        let mut page = pb::ChiefWork {
            target: Some(target),
            selection_revision,
            checked_ms: now,
            ..Default::default()
        };
        for id in ids {
            let mut request = self.chief_request(&id)?;
            if !self.chief_thread_exists(&request.thread_id)?
                || page
                    .target
                    .as_ref()
                    .is_some_and(|t| !t.request_id.is_empty() && request.thread_id != t.thread_id)
            {
                return Err(stale());
            }
            for link in &mut request.links {
                index(link)?;
                link.unavailable = !self.chief_link_current(link)?;
            }
            if !request.links.iter().any(|l| l.kind() == Kind::Message && !l.unavailable) {
                request.title = "Original message unavailable".into();
            }
            page.requests.push(request);
            if page.requests.len() > CHIEF_READ_TURNS_MAX || page.encoded_len() > CHIEF_READ_MAX_BYTES {
                page.requests.pop();
                page.cut = true;
                break;
            }
        }
        Ok(page)
    }

    pub fn edit_chief_request(&self, change: pb::ChangeChiefRequest) -> Result<pb::ReadChiefWork> {
        let edit = change.edit();
        let target = change.target.ok_or_else(invalid)?;
        let mut link = change.link.ok_or_else(invalid)?;
        let edge = index(&link)?;
        let tx = self.conn().unchecked_transaction()?;
        let (prefix, version) = self.chief_selection(&target)?;
        if version != change.selection_revision {
            return Err(stale());
        }
        let mut request = if edit == Edit::Create {
            if !change.request_id.is_empty()
                || !change.revision.is_empty()
                || !target.request_id.is_empty()
                || change.title.trim().is_empty()
                || change.title.len() > CHIEF_TEXT_MAX_BYTES
                || link.kind() != Kind::Message
                || link.chat_id != target.thread_id
                || (!target.chat_id.is_empty() && prefix != edge)
            {
                return Err(invalid());
            }
            pb::ChiefRequest {
                request_id: new_id(),
                thread_id: target.thread_id.clone(),
                title: change.title.trim().into(),
                ..Default::default()
            }
        } else {
            if !is_valid_id(&change.request_id) || !change.title.is_empty() {
                return Err(invalid());
            }
            let request = self.chief_request(&change.request_id)?;
            if request.revision != change.revision
                || (target.chat_id.is_empty() && request.thread_id != target.thread_id)
                || !self.chief_thread_exists(&request.thread_id)?
                || if target.request_id.is_empty() {
                    self.engine_value(&format!("{prefix}{}", request.request_id))?.as_ref() != Some(&request.request_id)
                } else {
                    target.request_id != request.request_id
                }
            {
                return Err(stale());
            }
            request
        };
        let id = &request.request_id;
        let edge_key = format!("{edge}{id}");
        let mut changed = true;
        match edit {
            Edit::Create | Edit::Attach => {
                if link.unavailable {
                    return Err(invalid());
                }
                let current = self.chief_source(&link)?.ok_or_else(stale)?;
                if link.source_revision != current {
                    return Err(stale());
                }
                if request.links.contains(&link) {
                    changed = false;
                } else {
                    // A revised source is a distinct decision. Keep the prior reference as historical.
                    request.links.push(link);
                    self.set_engine_value(&edge_key, id)?;
                }
            }
            Edit::Detach => {
                link.unavailable = false;
                if !request.links.contains(&link) {
                    return Err(stale());
                }
                request.links.retain(|l| l != &link);
                if !request.links.iter().any(|l| l.kind() == Kind::Message) {
                    return Err(invalid());
                }
                if !request.links.iter().any(|l| index(l).as_ref().is_ok_and(|k| k == &edge)) {
                    self.conn().execute("DELETE FROM engine WHERE key=?1", [edge_key])?;
                }
            }
            Edit::Unspecified => return Err(invalid()),
        }
        if changed {
            request.revision = new_id().into_bytes();
            if request.encoded_len() > CHIEF_TEXT_MAX_BYTES || request.links.len() > CHIEF_READ_TURNS_MAX {
                return Err(StoreError::Full("This request is full.".into()));
            }
            self.chief_put(&key(id), &request)?;
            self.set_engine_value(&format!("chief.thread.{}.{id}", request.thread_id), id)?;
            self.set_engine_value(GENERATION, &new_id())?;
        }
        tx.commit()?;
        Ok(target)
    }

    pub fn put_action_with_requests(&self, action: &pb::ChiefAction, requests: &[pb::ChiefRequest], marker: Option<&str>) -> Result<()> {
        let Some(marker) = marker else {
            if !requests.is_empty() {
                return Err(invalid());
            }
            return self.put_chief_action(action);
        };
        let tx = self.conn().unchecked_transaction()?;
        if self.chief_action(&action.action_id)?.is_some() {
            return Err(stale());
        }
        self.put_chief_action(action)?;
        self.set_engine_value(&format!("chief.attempt.{}", action.action_id), marker)?;
        if !requests.is_empty() {
            self.seed_links(&action.thread_id, requests, |source| {
                source.kind() == Kind::Action && source.action_id == action.action_id
            })?;
        }
        tx.commit()?;
        Ok(())
    }

    pub(crate) fn seed_chief_requests(&self, plan: &pb::Plan, requests: &[pb::ChiefRequest]) -> Result<()> {
        if requests.is_empty() {
            return Ok(());
        }
        if !plan.requires_worker_reports || plan.state() != pb::PlanState::Proposed {
            return Err(invalid());
        }
        self.seed_links(&plan.thread_id, requests, |source| {
            matches!(source.kind(), Kind::Task | Kind::Question) && source.plan_id == plan.plan_id
        })
    }

    // One transaction puts the work and every association in both directions.
    fn seed_links(&self, thread: &str, requests: &[pb::ChiefRequest], belongs: impl Fn(&Link) -> bool) -> Result<()> {
        if requests.len() > CHIEF_READ_TURNS_MAX {
            return Err(invalid());
        }
        for seed in requests {
            if seed.title.trim().is_empty() || seed.links.len() > CHIEF_READ_TURNS_MAX {
                return Err(invalid());
            }
            let mut record = pb::ChiefRequest {
                thread_id: thread.into(),
                request_id: new_id(),
                title: seed.title.clone(),
                revision: new_id().into_bytes(),
                ..Default::default()
            };
            let mut origin = false;
            let mut assigned = false;
            for source in &seed.links {
                let edge = index(source)?;
                match source.kind() {
                    Kind::Message if source.chat_id == thread => origin = true,
                    _ if belongs(source) => assigned = true,
                    _ => return Err(invalid()),
                }
                let mut link = source.clone();
                link.source_revision = self.chief_source(&link)?.ok_or_else(invalid)?;
                if !record.links.contains(&link) {
                    self.set_engine_value(&format!("{edge}{}", record.request_id), &record.request_id)?;
                    record.links.push(link);
                }
            }
            if !origin || !assigned || record.encoded_len() > CHIEF_TEXT_MAX_BYTES {
                return Err(invalid());
            }
            self.chief_put(&key(&record.request_id), &record)?;
            self.set_engine_value(
                &format!("chief.thread.{}.{}", record.thread_id, record.request_id),
                &record.request_id,
            )?;
        }
        self.set_engine_value(GENERATION, &new_id())
    }

    // The caller owns the same transaction that removes the workspace.
    // A different thread may keep a typed link, never a copy of a deleted message.
    pub(crate) fn remove_chief_work(&self, workspace: &str) -> Result<()> {
        let mut query = self.conn().prepare(
            "SELECT e.value FROM chat c JOIN engine e ON e.key GLOB 'chief.thread.' || c.chat_id || '.*'
             WHERE c.workspace_id=?1",
        )?;
        let ids = query
            .query_map([workspace], |row| row.get::<_, String>(0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        if !ids.is_empty() {
            for id in ids {
                let request = self.chief_request(&id)?;
                for link in &request.links {
                    self.conn()
                        .execute("DELETE FROM engine WHERE key=?1", [format!("{}{id}", index(link)?)])?;
                }
                self.conn().execute(
                    "DELETE FROM engine WHERE key IN (?1, ?2)",
                    params![key(&id), format!("chief.thread.{}.{id}", request.thread_id)],
                )?;
            }
            self.set_engine_value(GENERATION, &new_id())?;
        }
        if !is_valid_id(workspace) {
            return Ok(());
        }
        for action in self.actions_of_workspace(workspace)? {
            self.conn().execute(
                "DELETE FROM engine WHERE key IN (?1, ?2) OR (key GLOB 'chief.reminder.*' AND value=?3)",
                params![
                    format!("chief.attempt.{}", action.action_id),
                    format!("chief.original.{}", action.action_id),
                    action.action_id
                ],
            )?;
        }
        let scope = format!("chief.local.{workspace}.*");
        self.conn().execute(
            "DELETE FROM engine WHERE (key GLOB 'chief.attempt.*' OR key GLOB 'chief.resolution.*')
             AND key IN (SELECT value FROM engine WHERE key GLOB ?1)",
            [&scope],
        )?;
        self.conn().execute(
            "DELETE FROM engine WHERE key GLOB ?1 OR key GLOB ?2",
            params![scope, format!("chief.check.{workspace}.*")],
        )?;
        Ok(())
    }

    pub(crate) fn archive_chief_attempts(&self, plan: &pb::Plan) -> Result<()> {
        let Some(previous) = self.plan(&plan.plan_id)? else { return Ok(()) };
        for (lane, old) in previous
            .lanes
            .iter()
            .flat_map(|lane| lane.tasks.iter().map(move |task| (lane, task)))
        {
            let Some(attempt) = &old.attempt else { continue };
            let new = plan
                .lanes
                .iter()
                .flat_map(|lane| &lane.tasks)
                .find(|task| task.task_id == old.task_id);
            if attempt.has_resolution
                && new
                    .and_then(|t| t.attempt.as_ref())
                    .is_none_or(|a| !a.has_resolution || a.prompt_id != attempt.prompt_id || a.ended_ms != 0)
            {
                self.conn().execute(
                    "DELETE FROM engine WHERE key IN (?1,?2)",
                    params![
                        format!("chief.resolution.{}", attempt.prompt_id),
                        format!("chief.local.{}.resolution.{}", lane.workspace_id, attempt.prompt_id)
                    ],
                )?;
            }
            if !attempt.prompt_id.is_empty()
                && new
                    .and_then(|t| t.attempt.as_ref())
                    .is_none_or(|a| a.prompt_id != attempt.prompt_id)
            {
                let mut record = attempt.clone();
                record.has_resolution = false;
                if let Some(retry) = new
                    .and_then(|task| task.attempt.as_ref())
                    .filter(|a| a.report_only && a.original_prompt_id == attempt.prompt_id)
                {
                    record.outcome = pb::WorkerOutcome::Unconfirmed as i32;
                    record.ended_ms = retry.started_ms.max(record.started_ms);
                }
                let name = format!("chief.attempt.{}.{}.{}", plan.plan_id, old.task_id, attempt.prompt_id);
                self.chief_put(&name, &record)?;
                self.set_engine_value(&format!("chief.local.{}.attempt.{}", lane.workspace_id, attempt.prompt_id), &name)?;
            }
        }
        Ok(())
    }

    // The primary key starts with (chat_id, turn_id). Never materialize
    // unrelated turns in a long-lived chat just to price one assignment.
    pub fn chief_turn_usage(&self, workspace: &str, chat: &str, turn: &str) -> Result<(Option<u64>, Option<u64>)> {
        let (input, output): (Option<i64>, Option<i64>) = self.conn().query_row(
            "SELECT CASE WHEN count(*)=count(input_new) THEN sum(input_new) END,
                    CASE WHEN count(*)=count(output) THEN sum(output) END
             FROM usage_turn WHERE chat_id=?1 AND turn_id=?2 AND workspace_id=?3",
            params![chat, turn, workspace],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        let count = |value: Option<i64>| value.map(u64::try_from).transpose().map_err(|_| corrupt());
        Ok((count(input)?, count(output)?))
    }

    pub fn chief_task_retried(&self, plan: &str, task: &str) -> Result<bool> {
        if !is_valid_id(plan) || !is_valid_id(task) {
            return Err(invalid());
        }
        Ok(self.conn().query_row(
            "SELECT EXISTS(SELECT 1 FROM engine WHERE key GLOB ?1)",
            [format!("chief.attempt.{plan}.{task}.*")],
            |row| row.get(0),
        )?)
    }

    pub fn previous_chief_attempts(&self, plan: &str, task: &str) -> Result<Vec<pb::WorkerAttempt>> {
        if !is_valid_id(plan) || !is_valid_id(task) {
            return Err(invalid());
        }
        let mut query = self
            .conn()
            .prepare("SELECT unhex(value) FROM engine WHERE key GLOB ?1 ORDER BY rowid DESC LIMIT ?2")?;
        let rows = query.query_map(
            params![format!("chief.attempt.{plan}.{task}.*"), (CHIEF_READ_TURNS_MAX + 1) as i64],
            |row| row.get::<_, Vec<u8>>(0),
        )?;
        rows.map(|row| pb::WorkerAttempt::decode(row?.as_slice()).map_err(|_| corrupt()))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ChatPromptRow, ChatRow, ProjectRow};

    fn setup(store: &Store) -> Result<(pb::ReadChiefWork, Vec<Link>)> {
        let project = ProjectRow {
            project_id: new_id(),
            organization_id: store.first_organization_id()?,
            name: "Chief".into(),
            main_path: "/tmp/Chief".into(),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            branch_prefix: String::new(),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            created_ms: 1,
            chief: true,
        };
        store.insert_project(&project)?;
        let workspace = pb::Workspace {
            project_id: project.project_id,
            workspace_id: new_id(),
            name: "Chief".into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 2,
            ..Default::default()
        };
        store.insert_workspace(&workspace)?;
        let mut thread = ChatRow {
            chat_id: new_id(),
            workspace_id: workspace.workspace_id,
            title: "Chief".into(),
            agent: "codex".into(),
            model: String::new(),
            account: "a".into(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 3,
            active_ms: 3,
        };
        store.insert_chat(&thread)?;
        let target = pb::ReadChiefWork {
            thread_id: thread.chat_id.clone(),
            ..Default::default()
        };
        let mut messages = Vec::new();
        for n in 0..5 {
            if n == 4 {
                thread.chat_id = new_id();
                store.insert_chat(&thread)?;
            }
            let link = Link {
                kind: Kind::Message as i32,
                chat_id: thread.chat_id.clone(),
                prompt_id: new_id(),
                ..Default::default()
            };
            store.insert_chat_prompt(&ChatPromptRow {
                chat_id: link.chat_id.clone(),
                prompt_id: link.prompt_id.clone(),
                state: pb::PromptState::Delivered,
                author: String::new(),
                segment: 1,
                offset: n,
                accepted_ms: 10 + n,
            })?;
            messages.push(link);
        }
        Ok((target, messages))
    }

    fn edit(page: &pb::ChiefWork, request: &pb::ChiefRequest, op: Edit, link: &Link) -> pb::ChangeChiefRequest {
        pb::ChangeChiefRequest {
            target: page.target.clone(),
            selection_revision: page.selection_revision.clone(),
            edit: op as i32,
            request_id: request.request_id.clone(),
            revision: request.revision.clone(),
            link: Some(link.clone()),
            ..Default::default()
        }
    }

    #[test]
    fn e4803_unlink_a_clarification_from_its_own_conversation_once() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let (owner, messages) = setup(&store)?;
        let empty = store.chief_work_page(owner.clone(), 10)?;
        let mut create = edit(&empty, &pb::ChiefRequest::default(), Edit::Create, &messages[0]);
        create.title = "Report".into();
        store.edit_chief_request(create)?;
        let first = store.chief_work_page(owner.clone(), 11)?;
        let other = &messages[4];
        store.edit_chief_request(edit(&first, &first.requests[0], Edit::Attach, other))?;
        let target = pb::ReadChiefWork {
            thread_id: other.chat_id.clone(),
            chat_id: other.chat_id.clone(),
            prompt_id: other.prompt_id.clone(),
            ..Default::default()
        };
        let filtered = store.chief_work_page(target.clone(), 12)?;
        let unlink = edit(&filtered, &filtered.requests[0], Edit::Detach, other);
        let unrelated = store.chief_work_page(
            pb::ReadChiefWork {
                thread_id: other.chat_id.clone(),
                ..Default::default()
            },
            12,
        )?;
        assert!(
            store
                .edit_chief_request(edit(&unrelated, &filtered.requests[0], Edit::Detach, other))
                .is_err()
        );
        assert_eq!(store.edit_chief_request(unlink.clone())?, target);
        assert!(store.edit_chief_request(unlink).is_err());
        assert!(store.chief_work_page(target, 13)?.requests.is_empty());
        let remaining = store.chief_work_page(owner.clone(), 13)?;
        assert_eq!(remaining.requests[0].thread_id, owner.thread_id);
        assert_eq!(remaining.requests[0].links, [messages[0].clone()]);
        Ok(())
    }

    #[test]
    fn e4803_five_messages_share_one_task_and_decision_and_corrections_never_run_it() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let (target, m) = setup(&store)?;
        let plan = pb::Plan {
            plan_id: new_id(),
            thread_id: target.thread_id.clone(),
            state: pb::PlanState::Proposed as i32,
            requires_worker_reports: true,
            items: vec![pb::PlanItem {
                kind: pb::PlanItemKind::QuestionForOwner as i32,
                number: 1,
                ..Default::default()
            }],
            lanes: vec![pb::PlanLane {
                lane_id: new_id(),
                tasks: vec![pb::PlanTask {
                    task_id: new_id(),
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..Default::default()
        };
        let work = Link {
            kind: Kind::Task as i32,
            plan_id: plan.plan_id.clone(),
            lane_id: plan.lanes[0].lane_id.clone(),
            task_id: plan.lanes[0].tasks[0].task_id.clone(),
            ..Default::default()
        };
        let decision = Link {
            kind: Kind::Question as i32,
            plan_id: plan.plan_id.clone(),
            number: 1,
            ..Default::default()
        };
        let seed = |title: &str, links: Vec<Link>| pb::ChiefRequest {
            title: title.into(),
            links,
            ..Default::default()
        };
        let a = seed(
            "Export",
            vec![m[0].clone(), m[1].clone(), m[2].clone(), work.clone(), decision.clone()],
        );
        let b = seed("Dashboard", vec![m[0].clone(), m[2].clone(), work.clone(), decision]);
        let bad = seed("Wrong thread", vec![m[4].clone()]);
        assert!(store.put_plan_with_requests(&plan, &[a.clone(), bad]).is_err());
        assert!(store.plan(&plan.plan_id)?.is_none());
        assert!(store.chief_work_page(target.clone(), 20)?.requests.is_empty());
        store.put_plan_with_requests(&plan, &[a, b])?;
        let page = store.chief_work_page(target.clone(), 21)?;
        let dashboard = page.requests.iter().find(|r| r.title == "Dashboard").ok_or_else(invalid)?;
        let attach = edit(&page, dashboard, Edit::Attach, &m[4]);
        store.edit_chief_request(attach.clone())?;
        assert!(store.edit_chief_request(attach).is_err());
        for (msg, count) in m.iter().zip([2, 1, 2, 0, 1]) {
            let from_message = pb::ReadChiefWork {
                chat_id: msg.chat_id.clone(),
                prompt_id: msg.prompt_id.clone(),
                ..target.clone()
            };
            assert_eq!(store.chief_work_page(from_message, 22)?.requests.len(), count);
        }
        let page = store.chief_work_page(target.clone(), 23)?;
        let dashboard = page.requests.iter().find(|r| r.title == "Dashboard").ok_or_else(invalid)?;
        store.edit_chief_request(edit(&page, dashboard, Edit::Attach, &m[4]))?;
        store.edit_chief_request(edit(&page, dashboard, Edit::Detach, &m[2]))?;
        assert_eq!(store.chief_shared_requests(&m[2])?.len(), 1);
        assert_eq!(store.chief_shared_requests(&work)?.len(), 2);
        assert_eq!(store.plan(&plan.plan_id)?.as_ref(), Some(&plan));
        assert!(store.open_actions()?.is_empty());
        Ok(())
    }

    #[test]
    fn e4803_checked_creation_rejects_bad_sources_and_an_obsolete_selection() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let (target, m) = setup(&store)?;
        let page = store.chief_work_page(target.clone(), 10)?;
        let mut make = edit(&page, &pb::ChiefRequest::default(), Edit::Create, &m[0]);
        make.title = "Selected work".into();
        let mut other = make.clone();
        other.link = Some(Link {
            plan_id: new_id(),
            ..m[0].clone()
        });
        assert!(store.edit_chief_request(other).is_err());
        store.edit_chief_request(make.clone())?;
        assert!(store.edit_chief_request(make).is_err());
        let page = store.chief_work_page(target, 11)?;
        assert_eq!(page.requests.len(), 1);
        assert!(
            store
                .edit_chief_request(edit(&page, &page.requests[0], Edit::Detach, &m[0]))
                .is_err()
        );
        Ok(())
    }

    #[test]
    fn e4803_replaced_decisions_and_deleted_threads_cannot_reuse_private_links() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let (target, messages) = setup(&store)?;
        let page = store.chief_work_page(target.clone(), 10)?;
        let mut create = edit(&page, &pb::ChiefRequest::default(), Edit::Create, &messages[0]);
        create.title = "Chosen request".into();
        store.edit_chief_request(create)?;
        let page = store.chief_work_page(target.clone(), 11)?;
        let request = &page.requests[0];
        let wrong = pb::ReadChiefWork {
            thread_id: messages[4].chat_id.clone(),
            request_id: request.request_id.clone(),
            ..Default::default()
        };
        assert!(store.chief_work_page(wrong, 12).is_err());
        let mut item = pb::ChiefItem {
            item_id: new_id(),
            thread_id: target.thread_id.clone(),
            title: "First".into(),
            created_ms: 11,
            ..Default::default()
        };
        store.put_chief_item(&item)?;
        let mut link = Link {
            kind: Kind::Item as i32,
            item_id: item.item_id.clone(),
            ..Default::default()
        };
        assert!(store.edit_chief_request(edit(&page, request, Edit::Attach, &link)).is_err());
        link.source_revision = revision(&item);
        item.title = "Second".into();
        store.put_chief_item(&item)?;
        assert!(store.edit_chief_request(edit(&page, request, Edit::Attach, &link)).is_err());
        link.source_revision = revision(&item);
        store.edit_chief_request(edit(&page, request, Edit::Attach, &link))?;
        let workspace = store.chat(&target.thread_id)?.ok_or_else(invalid)?.workspace_id;
        let check = format!("chief.check.{workspace}.1");
        store.set_engine_value(&check, "observed")?;
        store.delete_workspace_rows(&workspace, "none", 13)?;
        assert!(store.engine_value(&key(&request.request_id))?.is_none());
        assert!(store.engine_value(&check)?.is_none());
        assert!(store.chief_shared_requests(&link)?.is_empty());
        Ok(())
    }

    #[test]
    fn e4805_same_millisecond_reminder_closes_the_original_attempt() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let mut plan = pb::Plan {
            plan_id: new_id(),
            requires_worker_reports: true,
            lanes: vec![pb::PlanLane {
                workspace_id: new_id(),
                tasks: vec![pb::PlanTask {
                    task_id: new_id(),
                    attempt: Some(pb::WorkerAttempt {
                        prompt_id: new_id(),
                        started_ms: 10,
                        ..Default::default()
                    }),
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..Default::default()
        };
        store.put_plan(&plan)?;
        let retry = plan.lanes[0].tasks[0].attempt.as_mut().ok_or_else(invalid)?;
        retry.report_only = true;
        retry.original_prompt_id = std::mem::replace(&mut retry.prompt_id, new_id());
        store.put_plan(&plan)?;
        let prior = store.previous_chief_attempts(&plan.plan_id, &plan.lanes[0].tasks[0].task_id)?;
        assert_eq!(prior.len(), 1);
        assert_eq!(prior[0].ended_ms, 10);
        Ok(())
    }

    #[test]
    fn e4805_replacing_an_attempt_preserves_the_claim_without_the_resolution() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let task_id = new_id();
        let mut plan = pb::Plan {
            plan_id: new_id(),
            thread_id: new_id(),
            state: pb::PlanState::Running as i32,
            requires_worker_reports: true,
            lanes: vec![pb::PlanLane {
                lane_id: new_id(),
                tasks: vec![pb::PlanTask {
                    task_id: task_id.clone(),
                    attempt: Some(pb::WorkerAttempt {
                        prompt_id: new_id(),
                        has_resolution: true,
                        report: Some(pb::WorkerReport {
                            summary: "missing example".into(),
                            outcome: pb::WorkerOutcome::Blocked as i32,
                            ..Default::default()
                        }),
                        ..Default::default()
                    }),
                    ..Default::default()
                }],
                ..Default::default()
            }],
            ..Default::default()
        };
        let prompt = plan.lanes[0].tasks[0].attempt.as_ref().ok_or_else(invalid)?.prompt_id.clone();
        let key = format!("chief.resolution.{prompt}");
        store.put_plan_with_details(&plan, &[], Some((&prompt, "owner note")))?;
        assert_eq!(store.engine_value(&key)?.as_deref(), Some("owner note"));
        plan.lanes[0].tasks[0].attempt = Some(pb::WorkerAttempt {
            prompt_id: new_id(),
            ..Default::default()
        });
        store.put_plan(&plan)?;
        store.put_plan(&plan)?;
        let past = store.previous_chief_attempts(&plan.plan_id, &task_id)?;
        assert_eq!(past.len(), 1);
        assert_eq!(past[0].report.as_ref().map(|r| r.summary.as_str()), Some("missing example"));
        assert!(!past[0].has_resolution);
        assert_eq!(store.engine_value(&key)?, None);
        Ok(())
    }
}
