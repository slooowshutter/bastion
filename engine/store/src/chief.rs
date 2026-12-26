//! Card S3001 (lead). The tables of part 30, Chief (CONTRACTS-30.md 2.4,
//! migration `0033_part30.sql`): `chief_action`, `chief_item`,
//! `chief_decision` and `plan`, and the two columns of a workspace that only
//! the owner's commands and Chief's starts change.
//!
//! An action, an item and a plan are stored whole, as their message of the
//! schema in `body`. The columns beside it are copies for the indexes: `put`
//! takes them from the body, so they never disagree with it.
//!
//! What is read with a row that exists is in the file of its table:
//! `Workspace.level` and `Workspace.chief_thread_id` in `workspaces.rs`,
//! `ProjectRow.chief` and `chief_project` in `projects.rs`,
//! `ChatPromptRow.author` in `chats.rs`.

use std::collections::HashSet;
use std::time::Duration;

use bastion_core::limits::{CHIEF_ANSWER_WINDOW, CHIEF_ANSWERS_MAX, CHIEF_CHOICES_MAX, CHIEF_TEXT_MAX_BYTES, EVENT_NAME_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use prost::Message;
use rusqlite::{OptionalExtension, params};
use sha2::{Digest, Sha256};

use crate::{Result, Store, StoreError};

/// A time or a count of a body for its INTEGER column.
fn i64_of(value: u64, what: &str) -> Result<i64> {
    i64::try_from(value).map_err(|_| StoreError::Corrupt(format!("{what} does not fit an integer: {value}")))
}

/// The message of a `body` column. `what` names the row in the error.
fn decode<M: Message + Default>(body: &[u8], what: &str) -> Result<M> {
    M::decode(body).map_err(|error| StoreError::Corrupt(format!("the body of {what} does not decode: {error}")))
}

/// A free-form answer never becomes part of the receipt, even as a choice label.
fn receipt_outcome(item: &pb::ChiefItem) -> Option<pb::ChiefReceiptOutcome> {
    use pb::{ChiefItemKind as Kind, ChiefReceiptOutcome as Outcome};

    if item.choices.len() > CHIEF_CHOICES_MAX || item.note.len() > CHIEF_TEXT_MAX_BYTES {
        return None;
    }
    let mut choices = HashSet::new();
    for choice in &item.choices {
        if choice.choice_id.trim().is_empty() || choice.label.trim().is_empty() || !choices.insert(choice.choice_id.as_str()) {
            return None;
        }
    }
    let answer = item.choice_id.as_str();
    let note = !item.note.trim().is_empty();
    match item.kind() {
        Kind::Question if choices.contains(answer) || (answer.is_empty() && note) => Some(Outcome::QuestionAnswered),
        Kind::Result if choices == HashSet::from(["right", "wrong"]) => match answer {
            "right" => Some(Outcome::LooksRight),
            "wrong" if note => Some(Outcome::SomethingWrong),
            _ => None,
        },
        Kind::Test if choices == HashSet::from(["works", "does_not_work"]) => match answer {
            "works" => Some(Outcome::Works),
            "does_not_work" => Some(Outcome::DoesNotWork),
            _ => None,
        },
        _ => None,
    }
}

impl Store {
    /// The bodies that a literal `SELECT body …` gives, in its order.
    fn bodies<M: Message + Default>(&self, sql: &str, values: impl rusqlite::Params, what: &str) -> Result<Vec<M>> {
        let mut statement = self.conn().prepare(sql)?;
        let rows = statement.query_map(values, |row| row.get::<_, Vec<u8>>(0))?;
        let mut found = Vec::new();
        for body in rows {
            found.push(decode(&body?, what)?);
        }
        Ok(found)
    }

    /// The one body that a literal `SELECT body … WHERE <id> = ?1` gives.
    fn body<M: Message + Default>(&self, sql: &str, id: &str, what: &str) -> Result<Option<M>> {
        let body: Option<Vec<u8>> = self.conn().query_row(sql, [id], |row| row.get(0)).optional()?;
        body.map(|body| decode(&body, what)).transpose()
    }

    // ------------------------------------------------------------ actions

    /// The action `action_id`. `None`: no such action.
    pub fn chief_action(&self, action_id: &str) -> Result<Option<pb::ChiefAction>> {
        self.body("SELECT body FROM chief_action WHERE action_id = ?1", action_id, "a chief_action")
    }

    /// Stores an action: a new row, or the row of its `action_id` replaced.
    /// `state` and `created_ms` of the row are those of the action.
    pub fn put_chief_action(&self, action: &pb::ChiefAction) -> Result<()> {
        self.conn().execute(
            "INSERT INTO chief_action (action_id, state, created_ms, body) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (action_id) DO UPDATE SET state = excluded.state, created_ms = excluded.created_ms, body = excluded.body",
            params![
                action.action_id,
                action.state,
                i64_of(action.created_ms, "created_ms")?,
                action.encode_to_vec()
            ],
        )?;
        Ok(())
    }

    /// The actions that are `HELD` or `DRAFT` (the open set of 2.3), oldest
    /// first by `created_ms`, then by the ID.
    pub fn open_actions(&self) -> Result<Vec<pb::ChiefAction>> {
        self.bodies(
            "SELECT body FROM chief_action WHERE state IN (?1, ?2) ORDER BY created_ms, action_id",
            params![pb::ChiefActionState::Held as i32, pb::ChiefActionState::Draft as i32],
            "a chief_action",
        )
    }

    /// Every action whose `workspace_id` is this one, of every state, oldest
    /// first.
    // ponytail: a read of every row. The table of 2.4 has no column for the
    // workspace; add one, with its index, when the count of actions makes
    // this slow.
    pub fn actions_of_workspace(&self, workspace_id: &str) -> Result<Vec<pb::ChiefAction>> {
        let all: Vec<pb::ChiefAction> =
            self.bodies("SELECT body FROM chief_action ORDER BY created_ms, action_id", [], "a chief_action")?;
        Ok(all.into_iter().filter(|action| action.workspace_id == workspace_id).collect())
    }

    // -------------------------------------------------------------- items

    /// The item `item_id`. `None`: no such item.
    pub fn chief_item(&self, item_id: &str) -> Result<Option<pb::ChiefItem>> {
        self.body("SELECT body FROM chief_item WHERE item_id = ?1", item_id, "a chief_item")
    }

    /// Stores an item: a new row, or the row of its `item_id` replaced.
    /// `answered_ms` and `created_ms` of the row are those of the item.
    pub fn put_chief_item(&self, item: &pb::ChiefItem) -> Result<()> {
        // A result can be replaced with the same ID and timestamp. Bind its
        // notice to the open revision, never write a marker from an answer.
        let transaction = if item.answered_ms == 0 && matches!(item.kind(), pb::ChiefItemKind::Question | pb::ChiefItemKind::Result) {
            let transaction = self.conn().unchecked_transaction()?;
            if self.chief_item(&item.item_id)?.as_ref() != Some(item) {
                self.mark_chief_notice(
                    &item_key(&item.item_id),
                    &item.thread_id,
                    &item.workspace_id,
                    &item.encode_to_vec(),
                    0,
                )?;
            }
            Some(transaction)
        } else {
            None
        };
        self.conn().execute(
            "INSERT INTO chief_item (item_id, answered_ms, created_ms, body) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (item_id) DO UPDATE SET answered_ms = excluded.answered_ms, created_ms = excluded.created_ms, body = excluded.body",
            params![
                item.item_id,
                i64_of(item.answered_ms, "answered_ms")?,
                i64_of(item.created_ms, "created_ms")?,
                item.encode_to_vec()
            ],
        )?;
        if let Some(transaction) = transaction {
            transaction.commit()?;
        }
        Ok(())
    }

    /// A replacement result can keep both the ID and creation time. Compare
    /// the original bytes in the same write that records the answer.
    pub fn answer_current_chief_item(
        &self,
        mut item: pb::ChiefItem,
        answer: pb::AnswerChiefItem,
        answered_ms: u64,
    ) -> Result<pb::ChiefItem> {
        let invalid = || StoreError::Invalid("Invalid Chief item or answer.".into());
        let mut labels = HashSet::new();
        if item.item_id != answer.item_id
            || !is_valid_id(&item.item_id)
            || !is_valid_id(&item.thread_id)
            || (!item.workspace_id.is_empty() && !is_valid_id(&item.workspace_id))
            || item.created_ms == 0
            || item.created_ms > answered_ms
            || i64::try_from(answered_ms).is_err()
            || item.answered_ms != 0
            || !item.choice_id.is_empty()
            || !item.note.is_empty()
            || item.title.trim().is_empty()
            || item.body.trim().is_empty()
            || item.title.len() > CHIEF_TEXT_MAX_BYTES
            || item.body.len() > CHIEF_TEXT_MAX_BYTES
            || item
                .decisions
                .iter()
                .any(|decision| decision.at_ms == 0 || i64::try_from(decision.at_ms).is_err())
            || item.choices.len() > CHIEF_CHOICES_MAX
            || item.choices.iter().any(|choice| {
                choice.choice_id.len() > EVENT_NAME_MAX_BYTES || choice.label.len() > EVENT_NAME_MAX_BYTES || !labels.insert(&choice.label)
            })
        {
            return Err(invalid());
        }

        let expected = item.encode_to_vec();
        item.choice_id = answer.choice_id;
        item.note = answer.note.trim().to_owned();
        item.answered_ms = answered_ms;
        // The older test path allowed a negative answer without a note.
        if receipt_outcome(&item).ok_or_else(invalid)? == pb::ChiefReceiptOutcome::DoesNotWork && item.note.is_empty() {
            return Err(invalid());
        }
        let changed = self.conn().execute(
            "UPDATE chief_item SET answered_ms = ?1, body = ?2
             WHERE item_id = ?3 AND created_ms = ?4 AND answered_ms = 0 AND body = ?5",
            params![
                i64_of(answered_ms, "answered_ms")?,
                item.encode_to_vec(),
                item.item_id,
                i64_of(item.created_ms, "created_ms")?,
                expected
            ],
        )?;
        if changed != 1 {
            return Err(StoreError::Refused("The Chief item has changed. Review it again.".into()));
        }
        Ok(item)
    }

    /// The items with no answer (`answered_ms` 0), oldest first by
    /// `created_ms`, then by the ID.
    pub fn open_items(&self) -> Result<Vec<pb::ChiefItem>> {
        self.bodies(
            "SELECT body FROM chief_item WHERE answered_ms = 0 ORDER BY created_ms, item_id",
            [],
            "a chief_item",
        )
    }

    /// Read the indexed range once. Validate even the extra row before reporting a truncated page.
    pub fn chief_answers(&self, target: pb::ReadChiefAnswers) -> Result<pb::ChiefAnswers> {
        if target.from_ms == 0
            || target.to_ms <= target.from_ms
            || i64::try_from(target.to_ms).is_err()
            || Duration::from_millis(target.to_ms - target.from_ms) > CHIEF_ANSWER_WINDOW
        {
            return Err(StoreError::Invalid("Invalid Chief answer interval.".into()));
        }
        let mut statement = self.conn().prepare(
            "SELECT item_id, created_ms, answered_ms, body FROM chief_item INDEXED BY chief_item_open
             WHERE answered_ms >= ?1 AND answered_ms < ?2
             ORDER BY answered_ms DESC, created_ms DESC, rowid DESC LIMIT ?3",
        )?;
        let limit = i64::try_from(CHIEF_ANSWERS_MAX + 1).map_err(|_| StoreError::Invalid("Invalid Chief answer limit.".into()))?;
        let mut rows = statement.query(params![i64_of(target.from_ms, "from_ms")?, i64_of(target.to_ms, "to_ms")?, limit])?;
        let mut receipts = Vec::new();
        let mut cut = false;
        while let Some(row) = rows.next()? {
            let corrupt = || StoreError::Corrupt("inconsistent Chief answer".into());
            let body = row.get_ref(3)?.as_blob().map_err(|_| corrupt())?;
            let item: pb::ChiefItem = decode(body, "a chief_item")?;
            // Matching the primary key also guarantees uniqueness across the entire page.
            if !is_valid_id(&item.item_id)
                || item.item_id != row.get::<_, String>(0)?
                || item.created_ms == 0
                || item.created_ms > item.answered_ms
                || i64_of(item.created_ms, "created_ms")? != row.get::<_, i64>(1)?
                || i64_of(item.answered_ms, "answered_ms")? != row.get::<_, i64>(2)?
            {
                return Err(corrupt());
            }
            let outcome = receipt_outcome(&item).ok_or_else(corrupt)?;
            if receipts.len() == CHIEF_ANSWERS_MAX {
                cut = true;
                break;
            }
            receipts.push(pb::ChiefReceipt {
                item_id: item.item_id,
                answered_ms: item.answered_ms,
                outcome: outcome as i32,
            });
        }
        Ok(pb::ChiefAnswers {
            target: Some(target),
            receipts,
            cut,
        })
    }

    // -------------------------------------------------------------- plans

    /// The plan `plan_id`. `None`: no such plan.
    pub fn plan(&self, plan_id: &str) -> Result<Option<pb::Plan>> {
        self.body("SELECT body FROM plan WHERE plan_id = ?1", plan_id, "a plan")
    }

    /// Stores a plan: a new row, or the row of its `plan_id` replaced.
    /// `state` and `created_ms` of the row are those of the plan.
    pub fn put_plan(&self, plan: &pb::Plan) -> Result<()> {
        self.put_plan_with_requests(plan, &[])
    }

    pub fn put_plan_with_requests(&self, plan: &pb::Plan, requests: &[pb::ChiefRequest]) -> Result<()> {
        self.put_plan_with_details(plan, requests, None)
    }

    pub fn put_plan_with_details(&self, plan: &pb::Plan, requests: &[pb::ChiefRequest], resolution: Option<(&str, &str)>) -> Result<()> {
        if !requests.is_empty() && (!plan.requires_worker_reports || self.plan(&plan.plan_id)?.is_some()) {
            return Err(StoreError::Invalid("Only a new proposal can create request links.".into()));
        }
        let transaction = if plan.requires_worker_reports {
            let transaction = self.conn().unchecked_transaction()?;
            self.archive_chief_attempts(plan)?;
            if let Some((prompt, text)) = resolution {
                let lane = plan
                    .lanes
                    .iter()
                    .find(|lane| {
                        lane.tasks
                            .iter()
                            .any(|t| t.attempt.as_ref().is_some_and(|a| a.has_resolution && a.prompt_id == prompt))
                    })
                    .ok_or_else(|| StoreError::Invalid("Resolution does not match the assignment.".into()))?;
                let key = format!("chief.resolution.{prompt}");
                self.set_engine_value(&key, text)?;
                self.set_engine_value(&format!("chief.local.{}.resolution.{prompt}", lane.workspace_id), &key)?;
            }
            self.mark_plan_exceptions(plan)?;
            Some(transaction)
        } else {
            None
        };
        self.conn().execute(
            "INSERT INTO plan (plan_id, state, created_ms, body) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (plan_id) DO UPDATE SET state = excluded.state, created_ms = excluded.created_ms, body = excluded.body",
            params![
                plan.plan_id,
                plan.state,
                i64_of(plan.created_ms, "created_ms")?,
                plan.encode_to_vec()
            ],
        )?;
        if let Some(transaction) = transaction {
            self.seed_chief_requests(plan, requests)?;
            transaction.commit()?;
        }
        Ok(())
    }

    /// The plans that are `PROPOSED` or `RUNNING` (the open set of 2.3),
    /// oldest first by `created_ms`, then by the ID.
    pub fn open_plans(&self) -> Result<Vec<pb::Plan>> {
        self.bodies(
            "SELECT body FROM plan WHERE state IN (?1, ?2) ORDER BY created_ms, plan_id",
            params![pb::PlanState::Proposed as i32, pb::PlanState::Running as i32],
            "a plan",
        )
    }

    /// Every plan, newest first by `created_ms`, then by the ID; at most
    /// `limit`.
    pub fn plans(&self, limit: usize) -> Result<Vec<pb::Plan>> {
        self.bodies(
            "SELECT body FROM plan ORDER BY created_ms DESC, plan_id DESC LIMIT ?1",
            [i64::try_from(limit).unwrap_or(i64::MAX)],
            "a plan",
        )
    }

    // ---------------------------------------------------------- decisions

    /// Adds a question of an agent that Chief answered in a workspace (7.3).
    pub fn add_decision(&self, workspace_id: &str, decision: &pb::ChiefDecision) -> Result<()> {
        self.conn().execute(
            "INSERT INTO chief_decision (workspace_id, at_ms, question, answer) VALUES (?1, ?2, ?3, ?4)",
            params![workspace_id, i64_of(decision.at_ms, "at_ms")?, decision.question, decision.answer],
        )?;
        Ok(())
    }

    /// The decisions of a workspace, oldest first; two of one moment in the
    /// order they were added.
    pub fn decisions_of(&self, workspace_id: &str) -> Result<Vec<pb::ChiefDecision>> {
        let mut statement = self
            .conn()
            .prepare("SELECT question, answer, at_ms FROM chief_decision WHERE workspace_id = ?1 ORDER BY at_ms, rowid")?;
        let rows = statement.query_map([workspace_id], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?, row.get::<_, i64>(2)?))
        })?;
        let mut decisions = Vec::new();
        for row in rows {
            let (question, answer, at_ms) = row?;
            decisions.push(pb::ChiefDecision {
                question,
                answer,
                at_ms: u64::try_from(at_ms).map_err(|_| StoreError::Corrupt(format!("chief_decision.at_ms holds {at_ms}")))?,
            });
        }
        Ok(decisions)
    }

    // ------------------------------------------------- a workspace's level

    /// Sets the level of a workspace (section 3). `NotFound` for no such
    /// workspace. `update_workspace` never writes this column.
    pub fn set_workspace_level(&self, workspace_id: &str, level: pb::WorkspaceLevel) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET level = ?2 WHERE workspace_id = ?1",
            params![workspace_id, level as i32],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("workspace {workspace_id}")));
        }
        Ok(())
    }

    /// Sets the thread of Chief that follows a workspace; empty for none.
    /// `NotFound` for no such workspace. `update_workspace` never writes
    /// this column.
    pub fn set_chief_thread(&self, workspace_id: &str, thread_id: &str) -> Result<()> {
        let changed = self.conn().execute(
            "UPDATE workspace SET chief_thread_id = ?2 WHERE workspace_id = ?1",
            params![workspace_id, thread_id],
        )?;
        if changed == 0 {
            return Err(StoreError::NotFound(format!("workspace {workspace_id}")));
        }
        Ok(())
    }
}

// Only references and fingerprints belong in the marker. Owner notes stay
// in the answered item and reports stay in the plan or the direct attempt.
const NOTICE: &str = "chief.notice.";

#[derive(Clone, PartialEq, Eq)]
pub struct ChiefNoticeId {
    key: String,
    pub prompt_id: String,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ChiefNoticeDispatch {
    First,
    Retry,
    Superseded,
}

pub enum ChiefNotice {
    Answer(Box<pb::ChiefItem>),
    Worker {
        thread_id: String,
        plan_id: String,
        task_id: String,
        chat_id: String,
        outcome: pb::WorkerOutcome,
    },
}

fn item_key(item_id: &str) -> String {
    format!("{NOTICE}item.{item_id}")
}

fn bad_marker() -> StoreError {
    StoreError::Corrupt("inconsistent Chief delivery marker".into())
}

type NoticeMarker = (String, Vec<u8>, i32, Option<Vec<u8>>);

fn marker(value: &str) -> Result<NoticeMarker> {
    let data: NoticeMarker = serde_json::from_str(value).map_err(|_| bad_marker())?;
    if !is_valid_id(&data.0) || data.1.len() != Sha256::output_size() {
        return Err(bad_marker());
    }
    Ok(data)
}

fn exception(outcome: pb::WorkerOutcome) -> bool {
    !matches!(outcome, pb::WorkerOutcome::Unspecified | pb::WorkerOutcome::Completed)
}

fn plan_exception(lane: &pb::PlanLane) -> Option<(&pb::PlanTask, &pb::WorkerAttempt)> {
    lane.tasks.iter().find_map(|task| {
        let attempt = task.attempt.as_ref()?;
        let relevant = matches!(
            (lane.state(), task.state()),
            (pb::PlanLaneState::NeedsYou, pb::PlanTaskState::Running) | (pb::PlanLaneState::Failed, pb::PlanTaskState::Failed)
        );
        (relevant && attempt.ended_ms != 0 && !attempt.prompt_id.is_empty() && exception(attempt.outcome())).then_some((task, attempt))
    })
}

fn worker_source(chat_id: &str, attempt: &[u8]) -> Vec<u8> {
    Sha256::new().chain_update(chat_id).chain_update(attempt).finalize().to_vec()
}

fn available(workspace: &pb::Workspace) -> bool {
    workspace.state() == pb::WorkspaceState::Ready
        && workspace.archived_ms == 0
        && workspace.moved_ms == 0
        && workspace.move_id.is_empty()
        && workspace.moved_to_host_id.is_empty()
}

impl Store {
    fn notice_hash(&self, thread_id: &str, workspace_id: &str, source: &[u8], outcome: i32) -> Result<Option<Vec<u8>>> {
        let Some(thread) = self.chat(thread_id)? else {
            return Ok(None);
        };
        let Some(home) = self.workspace(&thread.workspace_id)? else {
            return Ok(None);
        };
        if !available(&home) || !self.project(&home.project_id)?.is_some_and(|project| project.chief) {
            return Ok(None);
        }
        let workspace = if workspace_id.is_empty() {
            None
        } else {
            let Some(row) = self.workspace(workspace_id)? else {
                return Ok(None);
            };
            if !available(&row) {
                return Ok(None);
            }
            Some((row.workspace_id, row.created_ms, row.project_id, row.level, row.chief_thread_id))
        };
        let scope = serde_json::to_vec(&(
            self.engine_value("host_id")?,
            thread_id,
            thread.created_ms,
            home.workspace_id,
            home.created_ms,
            workspace,
            outcome,
        ))
        .map_err(|_| bad_marker())?;
        Ok(Some(Sha256::new().chain_update(scope).chain_update(source).finalize().to_vec()))
    }

    fn mark_chief_notice(&self, key: &str, thread_id: &str, workspace_id: &str, source: &[u8], outcome: i32) -> Result<()> {
        if let Some(hash) = self.notice_hash(thread_id, workspace_id, source, outcome)? {
            let data = serde_json::to_string(&(new_id(), hash, outcome, None::<Vec<u8>>)).map_err(|_| bad_marker())?;
            self.set_engine_value(key, &data)?;
        }
        Ok(())
    }

    fn mark_plan_exceptions(&self, plan: &pb::Plan) -> Result<()> {
        if !matches!(plan.state(), pb::PlanState::Running | pb::PlanState::Done) {
            return Ok(());
        }
        let before = self.plan(&plan.plan_id)?;
        for lane in &plan.lanes {
            let Some((task, attempt)) = plan_exception(lane) else { continue };
            let prior = before
                .as_ref()
                .and_then(|old| old.lanes.iter().find(|previous| previous.lane_id == lane.lane_id))
                .and_then(plan_exception);
            if prior.is_some_and(|(old, previous)| {
                old.task_id == task.task_id && previous.prompt_id == attempt.prompt_id && previous.outcome == attempt.outcome
            }) {
                continue;
            }
            // A transfer can itself cause an interrupted outcome. Never bind
            // the old worker's notice to its new owner's workspace.
            if !self.workspace(&lane.workspace_id)?.is_some_and(|row| {
                row.created_ms == attempt.workspace_created_ms
                    && row.chief_thread_id == plan.thread_id
                    && row.level() == pb::WorkspaceLevel::ChiefSteers
            }) {
                continue;
            }
            let key = format!("{NOTICE}plan.{}.{}.{}", plan.plan_id, lane.lane_id, task.task_id);
            let source = worker_source(&lane.chat_id, &attempt.encode_to_vec());
            self.mark_chief_notice(&key, &plan.thread_id, &lane.workspace_id, &source, attempt.outcome)?;
        }
        Ok(())
    }

    /// Complete a direct attempt and make its delivery discoverable together.
    pub fn put_chief_direct_notice(&self, action_id: &str, attempt: &pb::WorkerAttempt, encoded: &str) -> Result<()> {
        let transaction = self.conn().unchecked_transaction()?;
        let key = format!("chief.attempt.{action_id}");
        if self.engine_value(&key)?.as_deref() != Some(encoded) {
            self.set_engine_value(&key, encoded)?;
            if let Some(action) = self.chief_action(action_id)?
                && action.state() == pb::ChiefActionState::Done
                && attempt.outcome() != pb::WorkerOutcome::Unspecified
                && attempt.ended_ms != 0
                && self
                    .workspace(&action.workspace_id)?
                    .is_some_and(|row| row.created_ms == attempt.workspace_created_ms)
            {
                let key = format!("{NOTICE}direct.{action_id}");
                let source = worker_source(&action.chat_id, encoded.as_bytes());
                self.mark_chief_notice(&key, &action.thread_id, &action.workspace_id, &source, attempt.outcome)?;
            }
        }
        transaction.commit()?;
        Ok(())
    }

    pub fn chief_answer_notice(&self, item_id: &str) -> Result<Option<ChiefNoticeId>> {
        let key = item_key(item_id);
        self.engine_value(&key)?
            .map(|raw| {
                Ok(ChiefNoticeId {
                    key,
                    prompt_id: marker(&raw)?.0,
                })
            })
            .transpose()
    }

    /// Never collect historical answers. Only sources marked when opened
    /// participate, so upgrades cannot replay old work.
    pub fn chief_notice_ids(&self) -> Result<Vec<ChiefNoticeId>> {
        let mut statement = self.conn().prepare(
            "SELECT key,value FROM engine WHERE key GLOB ?1
             AND (key NOT GLOB ?2 OR EXISTS (SELECT 1 FROM chief_item WHERE item_id = substr(key,length(?3)+1) AND answered_ms > 0))
             ORDER BY rowid",
        )?;
        let rows = statement.query_map(
            params![format!("{NOTICE}*"), format!("{NOTICE}item.*"), format!("{NOTICE}item.")],
            |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)),
        )?;
        let mut ids = Vec::new();
        for row in rows {
            let (key, value) = row?;
            match marker(&value) {
                Ok((prompt_id, _, _, _)) => ids.push(ChiefNoticeId { key, prompt_id }),
                Err(error) => tracing::error!(%error,"a Chief notice cannot be recovered"),
            }
        }
        Ok(ids)
    }

    /// Compare against the live source again before dispatch. A newer
    /// generation is never removed by the old consumer.
    pub fn chief_notice(&self, id: &ChiefNoticeId) -> Result<Option<ChiefNotice>> {
        let Some(value) = self.engine_value(&id.key)? else {
            return Ok(None);
        };
        let (prompt_id, hash, outcome, _) = marker(&value)?;
        if prompt_id != id.prompt_id {
            return Ok(None);
        }
        let valid = |thread_id: &str, workspace_id: &str, source: &[u8]| -> Result<bool> {
            Ok(self.notice_hash(thread_id, workspace_id, source, outcome)?.as_ref() == Some(&hash))
        };
        let parts: Vec<_> = id.key.strip_prefix(NOTICE).ok_or_else(bad_marker)?.split('.').collect();
        match parts.as_slice() {
            ["item", item_id] => {
                let Some(item) = self.chief_item(item_id)? else { return Ok(None) };
                if item.answered_ms == 0 {
                    return Ok(None);
                }
                if item.item_id != *item_id || receipt_outcome(&item).is_none() {
                    return Err(bad_marker());
                }
                let open = pb::ChiefItem {
                    note: String::new(),
                    choice_id: String::new(),
                    answered_ms: 0,
                    ..item.clone()
                };
                Ok(valid(&item.thread_id, &item.workspace_id, &open.encode_to_vec())?.then(|| ChiefNotice::Answer(Box::new(item))))
            }
            ["plan", plan_id, lane_id, task_id] => {
                let Some(plan) = self.plan(plan_id)? else { return Ok(None) };
                let Some(lane) = plan.lanes.iter().find(|lane| lane.lane_id == *lane_id) else {
                    return Ok(None);
                };
                let Some((task, attempt)) = plan_exception(lane) else {
                    return Ok(None);
                };
                if !plan.requires_worker_reports
                    || !matches!(plan.state(), pb::PlanState::Running | pb::PlanState::Done)
                    || task.task_id != *task_id
                    || attempt.outcome != outcome
                    || !valid(
                        &plan.thread_id,
                        &lane.workspace_id,
                        &worker_source(&lane.chat_id, &attempt.encode_to_vec()),
                    )?
                {
                    return Ok(None);
                }
                Ok(Some(ChiefNotice::Worker {
                    thread_id: plan.thread_id,
                    plan_id: plan.plan_id,
                    task_id: task.task_id.clone(),
                    chat_id: lane.chat_id.clone(),
                    outcome: attempt.outcome(),
                }))
            }
            ["direct", action_id] => {
                let Some(action) = self.chief_action(action_id)? else {
                    return Ok(None);
                };
                let Some(attempt) = self.engine_value(&format!("chief.attempt.{action_id}"))? else {
                    return Ok(None);
                };
                if action.state() != pb::ChiefActionState::Done
                    || !valid(
                        &action.thread_id,
                        &action.workspace_id,
                        &worker_source(&action.chat_id, attempt.as_bytes()),
                    )?
                {
                    return Ok(None);
                }
                Ok(Some(ChiefNotice::Worker {
                    thread_id: action.thread_id,
                    plan_id: String::new(),
                    task_id: action.action_id,
                    chat_id: action.chat_id,
                    outcome: pb::WorkerOutcome::try_from(outcome).map_err(|_| bad_marker())?,
                }))
            }
            _ => Err(bad_marker()),
        }
    }

    /// Bind a dispatch ID to immutable bytes without copying an owner's
    /// note. Changed wording after an upgrade cannot reuse an uncertain ID.
    pub fn freeze_chief_notice(&self, id: &ChiefNoticeId, text: &str) -> Result<ChiefNoticeDispatch> {
        let Some(value) = self.engine_value(&id.key)? else {
            return Ok(ChiefNoticeDispatch::Superseded);
        };
        let mut data = marker(&value)?;
        if data.0 != id.prompt_id {
            return Ok(ChiefNoticeDispatch::Superseded);
        }
        let hash = Sha256::digest(text).to_vec();
        if let Some(known) = data.3 {
            return if known == hash {
                Ok(ChiefNoticeDispatch::Retry)
            } else {
                Err(bad_marker())
            };
        }
        data.3 = Some(hash);
        let frozen = serde_json::to_string(&data).map_err(|_| bad_marker())?;
        let written = self.conn().execute(
            "UPDATE engine SET value = ?1 WHERE key = ?2 AND value = ?3",
            params![frozen, id.key, value],
        )?;
        Ok(if written == 1 {
            ChiefNoticeDispatch::First
        } else {
            ChiefNoticeDispatch::Superseded
        })
    }

    pub fn finish_chief_notice(&self, id: &ChiefNoticeId) -> Result<()> {
        if let Some(value) = self.engine_value(&id.key)?
            && marker(&value)?.0 == id.prompt_id
        {
            self.conn()
                .execute("DELETE FROM engine WHERE key = ?1 AND value = ?2", params![id.key, value])?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use bastion_protocol::ids::new_id;

    use super::*;
    use crate::{ChatPromptRow, ChatRow, ProjectRow};

    fn project(store: &Store, name: &str, chief: bool, created_ms: u64) -> ProjectRow {
        ProjectRow {
            project_id: new_id(),
            name: name.into(),
            organization_id: store.first_organization_id().expect("the organization"),
            kind: if chief { pb::ProjectKind::Folder } else { pb::ProjectKind::Git },
            origin_url: String::new(),
            main_path: format!("/tmp/{name}"),
            settings: pb::ProjectSettings {
                base_branch: "main".into(),
                ..Default::default()
            },
            branch_prefix: String::new(),
            created_ms,
            chief,
        }
    }

    fn workspace(project_id: &str, name: &str) -> pb::Workspace {
        pb::Workspace {
            workspace_id: new_id(),
            project_id: project_id.into(),
            name: name.into(),
            state: pb::WorkspaceState::Ready as i32,
            created_ms: 10,
            ..Default::default()
        }
    }

    fn action(state: pb::ChiefActionState, workspace_id: &str, created_ms: u64) -> pb::ChiefAction {
        pb::ChiefAction {
            action_id: new_id(),
            thread_id: "thread".into(),
            kind: pb::ChiefActionKind::Send as i32,
            state: state as i32,
            workspace_id: workspace_id.into(),
            text: "Fix the login.".into(),
            created_ms,
            ..Default::default()
        }
    }

    #[test]
    fn s3001_an_action_round_trips_and_the_lists_follow_its_state() {
        use pb::ChiefActionState::{Done, Draft, Dropped, Failed, Held, Undone};
        let store = Store::open_in_memory(1).expect("open");
        assert_eq!(store.chief_action("none").expect("read"), None);
        assert!(store.open_actions().expect("list").is_empty());

        let held = action(Held, "w1", 300);
        let draft = action(Draft, "w2", 100);
        let done = action(Done, "w1", 200);
        for one in [&held, &draft, &done] {
            store.put_chief_action(one).expect("put");
        }
        assert_eq!(store.chief_action(&held.action_id).expect("read"), Some(held.clone()));
        assert_eq!(
            store.open_actions().expect("list"),
            [draft.clone(), held.clone()],
            "HELD and DRAFT, oldest first"
        );
        assert_eq!(
            store.actions_of_workspace("w1").expect("of w1"),
            [done.clone(), held.clone()],
            "every state, oldest first"
        );
        assert!(store.actions_of_workspace("w3").expect("of w3").is_empty());

        // A put of the same ID replaces the row, with its indexed columns.
        for (state, open) in [(Undone, 1), (Failed, 1), (Dropped, 1), (Done, 1), (Held, 2)] {
            let changed = pb::ChiefAction {
                state: state as i32,
                problem: "why".into(),
                ended_ms: 900,
                ..held.clone()
            };
            store.put_chief_action(&changed).expect("put again");
            assert_eq!(store.chief_action(&held.action_id).expect("read"), Some(changed));
            assert_eq!(store.open_actions().expect("list").len(), open, "{state:?}");
        }
        let rows: i64 = store
            .conn()
            .query_row("SELECT count(*) FROM chief_action", [], |row| row.get(0))
            .expect("count");
        assert_eq!(rows, 3);
        // Two of one moment: by the ID.
        let (mut a, mut b) = (action(Draft, "w9", 50), action(Draft, "w9", 50));
        if a.action_id > b.action_id {
            std::mem::swap(&mut a, &mut b);
        }
        store.put_chief_action(&b).expect("put");
        store.put_chief_action(&a).expect("put");
        assert_eq!(store.actions_of_workspace("w9").expect("of w9"), [a, b]);
    }

    #[test]
    fn s3001_an_item_round_trips_and_leaves_the_open_ones_when_answered() {
        let store = Store::open_in_memory(1).expect("open");
        let item = |created_ms: u64| pb::ChiefItem {
            item_id: new_id(),
            thread_id: "thread".into(),
            kind: pb::ChiefItemKind::Question as i32,
            workspace_id: "w1".into(),
            title: "Which color?".into(),
            body: "The button.".into(),
            choices: vec![pb::ChiefChoice {
                choice_id: "blue".into(),
                label: "Blue".into(),
            }],
            decisions: vec![pb::ChiefDecision {
                question: "q".into(),
                answer: "a".into(),
                at_ms: 3,
            }],
            created_ms,
            ..Default::default()
        };
        let (newer, older) = (item(200), item(100));
        store.put_chief_item(&newer).expect("put");
        store.put_chief_item(&older).expect("put");
        assert_eq!(store.chief_item("none").expect("read"), None);
        assert_eq!(store.chief_item(&newer.item_id).expect("read"), Some(newer.clone()));
        assert_eq!(store.open_items().expect("open"), [older.clone(), newer.clone()], "oldest first");

        let answered = pb::ChiefItem {
            choice_id: "blue".into(),
            note: "as the logo".into(),
            answered_ms: 500,
            ..older.clone()
        };
        store.put_chief_item(&answered).expect("put again");
        assert_eq!(store.chief_item(&older.item_id).expect("read"), Some(answered));
        assert_eq!(store.open_items().expect("open"), [newer]);
    }

    #[test]
    fn s3001_a_plan_round_trips_and_the_lists_follow_its_state() {
        use pb::PlanState::{Done, Proposed, Running, Stopped};
        let store = Store::open_in_memory(1).expect("open");
        let plan = |state: pb::PlanState, created_ms: u64| pb::Plan {
            plan_id: new_id(),
            thread_id: "thread".into(),
            title: format!("plan {created_ms}"),
            state: state as i32,
            items: vec![pb::PlanItem {
                number: 1,
                said: "make the button blue".into(),
                kind: pb::PlanItemKind::Task as i32,
                ..Default::default()
            }],
            lanes: vec![pb::PlanLane {
                lane_id: new_id(),
                title: "The button".into(),
                tasks: vec![pb::PlanTask {
                    task_id: new_id(),
                    items: vec![1],
                    files: vec!["a.swift".into()],
                    ..Default::default()
                }],
                steps: vec![pb::PlanStep {
                    kind: pb::PlanStepKind::OwnerTest as i32,
                    ..Default::default()
                }],
                ..Default::default()
            }],
            cost: "1 workspaces".into(),
            created_ms,
            ..Default::default()
        };
        let proposed = plan(Proposed, 300);
        let running = plan(Running, 100);
        let done = plan(Done, 200);
        let stopped = plan(Stopped, 400);
        for one in [&proposed, &running, &done, &stopped] {
            store.put_plan(one).expect("put");
        }
        assert_eq!(store.plan("none").expect("read"), None);
        assert_eq!(store.plan(&done.plan_id).expect("read"), Some(done.clone()));
        assert_eq!(
            store.open_plans().expect("open"),
            [running.clone(), proposed.clone()],
            "PROPOSED and RUNNING, oldest first"
        );
        assert_eq!(
            store.plans(50).expect("all"),
            [stopped.clone(), proposed.clone(), done.clone(), running.clone()],
            "newest first"
        );
        assert_eq!(store.plans(2).expect("two"), [stopped.clone(), proposed.clone()]);
        assert!(store.plans(0).expect("none").is_empty());

        let ended = pb::Plan {
            state: Done as i32,
            ended_ms: 900,
            ..running.clone()
        };
        store.put_plan(&ended).expect("put again");
        assert_eq!(store.plan(&running.plan_id).expect("read"), Some(ended));
        assert_eq!(store.open_plans().expect("open"), [proposed]);
        assert_eq!(store.plans(50).expect("all").len(), 4);
    }

    #[test]
    fn s3001_a_body_that_does_not_decode_is_corrupt() {
        let store = Store::open_in_memory(1).expect("open");
        store
            .conn()
            .execute("INSERT INTO plan (plan_id, state, created_ms, body) VALUES ('p', 1, 1, x'ff')", [])
            .expect("a broken row");
        assert!(matches!(store.plan("p"), Err(StoreError::Corrupt(_))));
        assert!(matches!(store.open_plans(), Err(StoreError::Corrupt(_))));
    }

    #[test]
    fn s3001_the_decisions_of_a_workspace_are_kept_in_their_order() {
        let store = Store::open_in_memory(1).expect("open");
        let decision = |question: &str, at_ms: u64| pb::ChiefDecision {
            question: question.into(),
            answer: format!("answer to {question}"),
            at_ms,
        };
        assert!(store.decisions_of("w1").expect("none").is_empty());
        store.add_decision("w1", &decision("second", 20)).expect("add");
        store.add_decision("w1", &decision("first", 10)).expect("add");
        store.add_decision("w1", &decision("third", 20)).expect("add");
        store.add_decision("w2", &decision("other", 5)).expect("add");
        assert_eq!(
            store.decisions_of("w1").expect("of w1"),
            [decision("first", 10), decision("second", 20), decision("third", 20)]
        );
        assert_eq!(store.decisions_of("w2").expect("of w2"), [decision("other", 5)]);
    }

    #[test]
    fn s3001_the_level_and_the_thread_of_a_workspace() {
        let store = Store::open_in_memory(1).expect("open");
        let row = project(&store, "app", false, 5);
        store.insert_project(&row).expect("project");
        let made = workspace(&row.project_id, "caracas");
        store.insert_workspace(&made).expect("workspace");
        // As it was stored: the engine reads 0 as "You steer".
        let read = store.workspace(&made.workspace_id).expect("read").expect("there");
        assert_eq!((read.level, read.chief_thread_id.as_str()), (0, ""));

        store
            .set_workspace_level(&made.workspace_id, pb::WorkspaceLevel::ChiefSteers)
            .expect("level");
        store.set_chief_thread(&made.workspace_id, "thread-1").expect("thread");
        let read = store.workspace(&made.workspace_id).expect("read").expect("there");
        assert_eq!(read.level(), pb::WorkspaceLevel::ChiefSteers);
        assert_eq!(read.chief_thread_id, "thread-1");
        assert_eq!(store.workspaces().expect("all"), std::slice::from_ref(&read));
        assert_eq!(
            store.workspaces_of(&row.project_id).expect("of the project"),
            std::slice::from_ref(&read)
        );

        // A step that read the workspace before the owner took it back
        // writes its other columns, and not the old level.
        store
            .set_workspace_level(&made.workspace_id, pb::WorkspaceLevel::YouSteer)
            .expect("level");
        let stale = pb::Workspace {
            name: "caracas-2".into(),
            ..read.clone()
        };
        store.update_workspace(&stale).expect("update");
        let now = store.workspace(&made.workspace_id).expect("read").expect("there");
        assert_eq!((now.name.as_str(), now.level()), ("caracas-2", pb::WorkspaceLevel::YouSteer));
        assert_eq!(now.chief_thread_id, "thread-1", "the thread stays");
        store.set_chief_thread(&made.workspace_id, "").expect("no thread");
        assert_eq!(
            store.workspace(&made.workspace_id).expect("read").expect("there").chief_thread_id,
            ""
        );

        // One that is made with its level keeps it.
        let steered = pb::Workspace {
            level: pb::WorkspaceLevel::ChiefSteers as i32,
            chief_thread_id: "thread-2".into(),
            ..workspace(&row.project_id, "lima")
        };
        store.insert_workspace(&steered).expect("workspace");
        assert_eq!(store.workspace(&steered.workspace_id).expect("read"), Some(steered));

        assert!(matches!(
            store.set_workspace_level(&new_id(), pb::WorkspaceLevel::ChiefDrafts),
            Err(StoreError::NotFound(_))
        ));
        assert!(matches!(store.set_chief_thread(&new_id(), "t"), Err(StoreError::NotFound(_))));
    }

    #[test]
    fn s3001_chief_of_a_project_is_set_at_its_insert() {
        let store = Store::open_in_memory(1).expect("open");
        assert_eq!(store.chief_project().expect("none"), None);
        let plain = project(&store, "app", false, 5);
        store.insert_project(&plain).expect("project");
        assert_eq!(store.chief_project().expect("none"), None);
        let chief = project(&store, "Chief", true, 9);
        store.insert_project(&chief).expect("chief");
        assert_eq!(store.chief_project().expect("read"), Some(chief.clone()));
        assert_eq!(store.project(&chief.project_id).expect("read"), Some(chief.clone()));
        assert_eq!(store.projects().expect("all"), [plain.clone(), chief.clone()]);
        assert_eq!(store.project_by_main_path(&chief.main_path).expect("by path"), Some(chief.clone()));

        // An update keeps it, whatever the row says.
        let renamed = ProjectRow {
            name: "Chief 2".into(),
            chief: false,
            ..chief.clone()
        };
        store.update_project(&renamed).expect("update");
        let read = store.project(&chief.project_id).expect("read").expect("there");
        assert_eq!((read.name.as_str(), read.chief), ("Chief 2", true));
        let turned = ProjectRow {
            chief: true,
            ..plain.clone()
        };
        store.update_project(&turned).expect("update");
        assert!(!store.project(&plain.project_id).expect("read").expect("there").chief);
    }

    fn notice_thread(store: &Store) -> Result<ChatRow> {
        let row = project(store, "Chief", true, 5);
        store.insert_project(&row)?;
        let home = workspace(&row.project_id, "Home");
        store.insert_workspace(&home)?;
        let thread = ChatRow {
            chat_id: new_id(),
            workspace_id: home.workspace_id,
            agent: "claude".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 10,
            active_ms: 10,
        };
        store.insert_chat(&thread)?;
        Ok(thread)
    }

    #[test]
    fn e4802_reopen_at_each_boundary_and_never_replay_an_old_answer() -> std::result::Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("test.sqlite");
        let open = || Store::open(&path, 1);
        let store = open()?;
        let thread = notice_thread(&store)?;
        let mut item = pb::ChiefItem {
            thread_id: thread.chat_id.clone(),
            item_id: new_id(),
            kind: pb::ChiefItemKind::Question as i32,
            created_ms: 11,
            title: "Which color?".into(),
            body: "Color one".into(),
            ..Default::default()
        };
        // An answer that predates the rollout is never discovered by scanning old items.
        store.put_chief_item(&pb::ChiefItem {
            item_id: new_id(),
            answered_ms: 12,
            note: "blue".into(),
            ..item.clone()
        })?;
        store.put_chief_item(&item)?;
        let first = store.chief_answer_notice(&item.item_id)?.ok_or("missing marker")?;
        store.put_chief_item(&item)?;
        assert_eq!(
            store.chief_answer_notice(&item.item_id)?.ok_or("lost marker")?.prompt_id,
            first.prompt_id
        );
        item.body = "Color two".into();
        store.put_chief_item(&item)?;
        let second = store.chief_answer_notice(&item.item_id)?.ok_or("missing replacement")?;
        assert_ne!(first.prompt_id, second.prompt_id);
        store.finish_chief_notice(&first)?;
        drop(store);
        let store = open()?;
        assert!(store.chief_notice_ids()?.is_empty());
        let ask = pb::AnswerChiefItem {
            item_id: item.item_id.clone(),
            choice_id: String::new(),
            note: "private answer".into(),
        };
        store.answer_current_chief_item(item.clone(), ask.clone(), 14)?;
        assert!(store.answer_current_chief_item(item, ask, 15).is_err());
        drop(store);
        let store = open()?;
        let ids = store.chief_notice_ids()?;
        assert_eq!(ids.len(), 1);
        assert_eq!(ids[0].prompt_id, second.prompt_id);
        assert!(matches!(store.chief_notice(&ids[0])?,Some(ChiefNotice::Answer(answer)) if answer.note=="private answer"));
        assert_eq!(store.freeze_chief_notice(&ids[0], "private answer")?, ChiefNoticeDispatch::First);
        drop(store);
        let store = open()?;
        assert_eq!(store.freeze_chief_notice(&second, "private answer")?, ChiefNoticeDispatch::Retry);
        assert!(store.freeze_chief_notice(&second, "different answer").is_err());
        let value = store.engine_value(&second.key)?.ok_or("no frozen marker")?;
        assert!(!value.contains("private answer") && !value.contains("Color two"));
        store.insert_chat_prompt(&ChatPromptRow {
            chat_id: thread.chat_id.clone(),
            prompt_id: second.prompt_id.clone(),
            author: "bastion".into(),
            state: pb::PromptState::Accepted,
            segment: 1,
            offset: 0,
            accepted_ms: 16,
        })?;
        drop(store);
        let store = open()?;
        let id = store.chief_notice_ids()?.pop().ok_or("no pending notice")?;
        assert_eq!(
            store.chat_prompt(&thread.chat_id, &id.prompt_id)?.ok_or("no accepted row")?.state,
            pb::PromptState::Accepted
        );
        store.set_chat_prompt_state(&thread.chat_id, &id.prompt_id, pb::PromptState::Delivered)?;
        drop(store);
        let store = open()?;
        assert_eq!(
            store.chat_prompt(&thread.chat_id, &id.prompt_id)?.ok_or("no delivered row")?.state,
            pb::PromptState::Delivered
        );
        store.finish_chief_notice(&id)?;
        drop(store);
        assert!(open()?.chief_notice_ids()?.is_empty());
        Ok(())
    }

    #[test]
    fn e4802_a_stopped_plan_and_a_reassigned_workspace_cannot_resume() -> std::result::Result<(), Box<dyn std::error::Error>> {
        let store = Store::open_in_memory(1)?;
        let thread = notice_thread(&store)?;
        let project = project(&store, "App", false, 7);
        store.insert_project(&project)?;
        let space = pb::Workspace {
            level: pb::WorkspaceLevel::ChiefSteers as i32,
            chief_thread_id: thread.chat_id.clone(),
            ..workspace(&project.project_id, "Export")
        };
        store.insert_workspace(&space)?;
        let attempt = pb::WorkerAttempt {
            prompt_id: new_id(),
            ended_ms: 18,
            outcome: pb::WorkerOutcome::Blocked as i32,
            workspace_created_ms: space.created_ms,
            ..Default::default()
        };
        let task = pb::PlanTask {
            task_id: new_id(),
            state: pb::PlanTaskState::Running as i32,
            attempt: Some(attempt.clone()),
            ..Default::default()
        };
        let lane = pb::PlanLane {
            lane_id: new_id(),
            workspace_id: space.workspace_id.clone(),
            state: pb::PlanLaneState::NeedsYou as i32,
            tasks: vec![task],
            ..Default::default()
        };
        let mut plan = pb::Plan {
            plan_id: new_id(),
            thread_id: thread.chat_id.clone(),
            requires_worker_reports: true,
            state: pb::PlanState::Running as i32,
            lanes: vec![lane],
            ..Default::default()
        };
        store.put_plan(&plan)?;
        let id = store.chief_notice_ids()?.pop().ok_or("no exception")?;
        store.put_plan(&plan)?;
        assert!(matches!(
            store.chief_notice(&id)?,
            Some(ChiefNotice::Worker {
                outcome: pb::WorkerOutcome::Blocked,
                ..
            })
        ));
        plan.state = pb::PlanState::Stopped as i32;
        store.put_plan(&plan)?;
        assert!(store.chief_notice(&id)?.is_none());
        store.finish_chief_notice(&id)?;
        let action = pb::ChiefAction {
            thread_id: thread.chat_id.clone(),
            ..action(pb::ChiefActionState::Done, &space.workspace_id, 12)
        };
        store.put_chief_action(&action)?;
        store.put_chief_direct_notice(&action.action_id, &attempt, "encoded")?;
        let direct = store.chief_notice_ids()?.pop().ok_or("no direct notice")?;
        assert!(store.chief_notice(&direct)?.is_some());
        store.set_chief_thread(&space.workspace_id, &new_id())?;
        assert!(store.chief_notice(&direct)?.is_none());
        Ok(())
    }

    #[test]
    fn s3001_the_author_of_a_prompt_is_stored_with_it() {
        let store = Store::open_in_memory(1).expect("open");
        let row = project(&store, "app", false, 5);
        store.insert_project(&row).expect("project");
        let made = workspace(&row.project_id, "caracas");
        store.insert_workspace(&made).expect("workspace");
        let chat = ChatRow {
            chat_id: new_id(),
            workspace_id: made.workspace_id.clone(),
            agent: "claude".into(),
            account: "a".into(),
            title: String::new(),
            model: String::new(),
            effort: String::new(),
            native_session_id: String::new(),
            last_seq: 0,
            cuts: 0,
            created_ms: 1,
            active_ms: 1,
        };
        store.insert_chat(&chat).expect("chat");
        for (offset, author) in [(0, ""), (100, "chief"), (200, "bastion")] {
            let prompt = ChatPromptRow {
                chat_id: chat.chat_id.clone(),
                prompt_id: new_id(),
                state: pb::PromptState::Accepted,
                segment: 1,
                offset,
                accepted_ms: 7,
                author: author.into(),
            };
            store.insert_chat_prompt(&prompt).expect("insert");
            assert_eq!(store.chat_prompt(&chat.chat_id, &prompt.prompt_id).expect("read"), Some(prompt));
        }
        let authors: Vec<String> = store
            .accepted_chat_prompts(&chat.chat_id)
            .expect("the queue")
            .into_iter()
            .map(|prompt| prompt.author)
            .collect();
        assert_eq!(authors, ["", "chief", "bastion"]);
    }
}

#[cfg(test)]
mod answer_tests {
    use super::*;
    use bastion_protocol::ids::new_id;

    fn question(created_ms: u64, answered_ms: u64) -> pb::ChiefItem {
        pb::ChiefItem {
            item_id: new_id(),
            kind: pb::ChiefItemKind::Question as i32,
            created_ms,
            answered_ms,
            note: "private answer".into(),
            ..Default::default()
        }
    }

    fn window() -> pb::ReadChiefAnswers {
        pb::ReadChiefAnswers { from_ms: 10, to_ms: 20 }
    }

    #[test]
    fn e4548_range_is_half_open_with_creation_then_insertion_breaking_ties() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let early = question(2, 10);
        let first = question(4, 15);
        let second = question(4, 15);
        let older = question(3, 15);
        for item in [&first, &second, &early, &older, &question(1, 9), &question(2, 20)] {
            store.put_chief_item(item)?;
        }
        let page = store.chief_answers(window())?;
        assert!(!page.cut);
        assert_eq!(page.target, Some(window()));
        let ids: Vec<_> = page.receipts.into_iter().map(|r| r.item_id).collect();
        assert_eq!(ids, [second.item_id, first.item_id, older.item_id, early.item_id]);
        Ok(())
    }

    #[test]
    fn e4548_an_invalid_extra_row_cannot_justify_cut() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        for _ in 0..CHIEF_ANSWERS_MAX {
            store.put_chief_item(&question(1, 15))?;
        }
        assert!(!store.chief_answers(window())?.cut);
        let mut extra = question(1, 10);
        store.put_chief_item(&extra)?;
        let page = store.chief_answers(window())?;
        assert!(page.cut);
        assert_eq!(page.receipts.len(), CHIEF_ANSWERS_MAX);
        extra.note.clear();
        store.put_chief_item(&extra)?;
        assert!(store.chief_answers(window()).is_err());
        Ok(())
    }

    #[test]
    fn e4548_invalid_body_or_index_mismatch_rejects_the_whole_read() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let original = question(5, 12);
        store.put_chief_item(&original)?;
        store.put_chief_item(&question(7, 14))?;
        let mut other = original.clone();
        other.item_id = new_id();
        for body in [
            vec![0xff],
            other.encode_to_vec(),
            pb::ChiefItem {
                created_ms: 1,
                ..original.clone()
            }
            .encode_to_vec(),
            pb::ChiefItem {
                answered_ms: 10,
                ..original.clone()
            }
            .encode_to_vec(),
        ] {
            store.conn().execute(
                "UPDATE chief_item SET body = ?1 WHERE item_id = ?2",
                params![body, original.item_id],
            )?;
            assert!(store.chief_answers(window()).is_err());
        }
        Ok(())
    }

    #[test]
    fn e4548_rejects_malformed_answers_even_when_the_index_matches() -> Result<()> {
        let store = Store::open_in_memory(1)?;
        let choice = |id: &str| pb::ChiefChoice {
            choice_id: id.into(),
            label: id.into(),
        };
        let mut item = question(3, 12);
        item.choices = vec![choice("1")];
        item.choice_id = "1".into();
        store.put_chief_item(&item)?;
        assert_eq!(store.chief_answers(window())?.receipts.len(), 1);
        for bad in [
            pb::ChiefItem {
                created_ms: 0,
                ..item.clone()
            },
            pb::ChiefItem {
                created_ms: 13,
                ..item.clone()
            },
            pb::ChiefItem { kind: 0, ..item.clone() },
            pb::ChiefItem {
                choice_id: "2".into(),
                ..item.clone()
            },
            pb::ChiefItem {
                choices: vec![choice("1"), choice("1")],
                ..item.clone()
            },
            pb::ChiefItem {
                kind: pb::ChiefItemKind::Test as i32,
                choice_id: "works".into(),
                ..item.clone()
            },
            pb::ChiefItem {
                kind: pb::ChiefItemKind::Result as i32,
                choice_id: "wrong".into(),
                choices: vec![choice("right"), choice("wrong")],
                note: " ".into(),
                ..item.clone()
            },
        ] {
            store.put_chief_item(&bad)?;
            assert!(store.chief_answers(window()).is_err());
        }
        store.put_chief_item(&item)?;
        item.item_id = "invalid".into();
        store.put_chief_item(&item)?;
        assert!(store.chief_answers(window()).is_err());
        Ok(())
    }
}
