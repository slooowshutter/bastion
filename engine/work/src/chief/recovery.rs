//! Only decisions and report outcomes survive a restart. Each is its own
//! immutable batch. The existing sender serializes them with normal wakes.
use std::collections::HashMap;
use std::sync::{Arc, Mutex, Weak};
use std::time::Instant;

use bastion_core::EngineError;
use bastion_core::limits::{CHIEF_QUESTION_WAIT, CHIEF_WAKE_QUIET, PLAN_RECHECK};
use bastion_protocol::pb::{self, agent_event::Body, prompt_block::Block};
use bastion_store::chief::{ChiefNotice, ChiefNoticeDispatch, ChiefNoticeId};
use tokio::sync::{Notify, broadcast::error::RecvError};

use super::{AUTHOR_BASTION, ChiefEvent, wake};
use crate::engine::{Engine, Inner};
use crate::helpers::lock;

#[derive(Default)]
pub(super) struct State {
    changed: Arc<Notify>,
    watches: Mutex<HashMap<String, Watch>>,
}

pub(super) fn changed(engine: &Engine) {
    engine.inner.chief.recovery.changed.notify_one();
}

pub(super) fn start(engine: &Engine) {
    let weak = Arc::downgrade(&engine.inner);
    let events = engine.chief_events();
    let changed = engine.inner.chief.recovery.changed.clone();
    tokio::spawn(async move {
        if let Err(error) = tokio::spawn(run(weak.clone(), events, changed)).await
            && error.is_panic()
            && let Some(inner) = weak.upgrade()
        {
            Engine { inner }.task_panicked("Chief recovery", error);
        }
    });
}

async fn run(weak: Weak<Inner>, mut events: tokio::sync::broadcast::Receiver<ChiefEvent>, changed: Arc<Notify>) {
    let mut scan = tokio::time::interval(PLAN_RECHECK);
    scan.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    loop {
        tokio::select! {
            event = events.recv() => match event {
                Ok(ChiefEvent::PlanChanged { .. }
                    | ChiefEvent::ItemAnswered { .. }
                    | ChiefEvent::ActionEnded { .. }
                    | ChiefEvent::QuestionAsked { .. }
                    | ChiefEvent::WorkspaceChanged { .. }
                    | ChiefEvent::TurnEnded { .. })
                | Err(RecvError::Lagged(_)) => {}
                Err(RecvError::Closed) => return,
                _ => continue,
            },
            () = changed.notified() => {},
            _ = scan.tick() => {},
        }
        let Some(inner) = weak.upgrade() else { return };
        let engine = Engine { inner };
        if engine.registry().is_shutting_down() || engine.chats_stopping() {
            return;
        }
        if let Err(error) = reconcile(&engine).await {
            tracing::warn!(code = ?error.code, "Chief delivery will be checked again");
        }
        observe_workers(&engine).await;
    }
}

fn render(notice: ChiefNotice) -> (String, String) {
    match notice {
        ChiefNotice::Answer(item) => {
            let line = wake::answered_line(&item);
            (item.thread_id, Engine::chief_wake_line(&line))
        }
        ChiefNotice::Worker {
            thread_id,
            plan_id,
            task_id,
            chat_id,
            outcome,
        } => {
            let state = match outcome {
                pb::WorkerOutcome::Completed => "completed",
                pb::WorkerOutcome::Blocked => "blocked",
                pb::WorkerOutcome::Failed => "failed",
                pb::WorkerOutcome::Partial => "partial",
                pb::WorkerOutcome::Interrupted => "interrupted",
                pb::WorkerOutcome::Unconfirmed | pb::WorkerOutcome::Unspecified => "unconfirmed",
            };
            let line = if plan_id.is_empty() {
                format!("Worker assignment {task_id} in chat {chat_id} is {state}. Read the chat for the result before any follow-up.")
            } else {
                format!(
                    "Task {task_id} in plan {plan_id} is {state}. Read the plan. The runner owns resumption. Do not send the task again."
                )
            };
            (thread_id, line)
        }
    }
}

/// A delivered row requires a matching turn. When the row is missing,
/// even an acceptance in the journal rules out a second submission.
async fn journal_evidence(engine: &Engine, thread: &str, prompt: &str, missing_row: bool) -> Result<bool, EngineError> {
    let last = engine
        .watch_session(thread, None, false)
        .await?
        .reset
        .and_then(|(_, s)| s.chat)
        .ok_or_else(|| EngineError::internal("Chief recovery", "cannot verify the thread"))?
        .last_seq;
    let mut before = last.saturating_add(1);
    while before > 1 {
        let page = engine
            .read_events(pb::ReadEvents {
                chat_id: thread.to_owned(),
                before_seq: before,
            })
            .await?;
        if page.events.iter().any(|event| match &event.body {
            Some(Body::TurnStarted(turn)) => !event.turn_id.is_empty() && turn.prompt_id == prompt,
            Some(Body::Prompt(row)) => missing_row && row.prompt_id == prompt,
            _ => false,
        }) {
            return Ok(true);
        }
        if page.first_seq == 0 || page.first_seq >= before {
            return Err(EngineError::internal("Chief recovery", "the journal is incomplete"));
        }
        before = page.first_seq;
    }
    Ok(false)
}

/// A durable prompt row owns any further delivery. A cancellation is final.
/// Never submit an accepted prompt again to find out whether it ran.
async fn pending(engine: &Engine, id: &ChiefNoticeId, dispatch: bool) -> Result<Option<(String, String)>, EngineError> {
    let key = id.clone();
    let checked = engine
        .store_blocking(move |engine| {
            engine.store(|store| {
                let Some(notice) = store.chief_notice(&key)? else {
                    store.finish_chief_notice(&key)?;
                    return Ok(None);
                };
                let (thread, line) = render(notice);
                let prompt = store.chat_prompt(&thread, &key.prompt_id)?;
                let retry = if prompt.is_none() && dispatch {
                    match store.freeze_chief_notice(&key, &line)? {
                        ChiefNoticeDispatch::Superseded => return Ok(None),
                        ChiefNoticeDispatch::First => false,
                        ChiefNoticeDispatch::Retry => true,
                    }
                } else {
                    false
                };
                Ok(Some((thread, line, prompt, retry)))
            })
        })
        .await?;
    let Some((thread, line, prompt, retry)) = checked else {
        return Ok(None);
    };
    if retry {
        if journal_evidence(engine, &thread, &id.prompt_id, true).await? {
            return Err(EngineError::internal("Chief recovery", "the prompt index and journal disagree"));
        }
        // A long journal read may have raced a stop or a new acceptance.
        let key = id.clone();
        let current = engine
            .store_blocking(move |engine| {
                engine.store(|store| {
                    let Some(notice) = store.chief_notice(&key)? else { return Ok(None) };
                    let (thread, line) = render(notice);
                    if store.chat_prompt(&thread, &key.prompt_id)?.is_none()
                        && store.freeze_chief_notice(&key, &line)? == ChiefNoticeDispatch::Retry
                    {
                        return Ok(Some((thread, line)));
                    }
                    Ok(None)
                })
            })
            .await?;
        return Ok(current);
    }
    let Some(row) = prompt else { return Ok(Some((thread, line))) };
    if row.author != AUTHOR_BASTION {
        return Err(EngineError::internal("Chief recovery", "a prompt belongs to a different author"));
    }
    match row.state {
        pb::PromptState::Accepted => return Ok(None),
        pb::PromptState::Delivered if journal_evidence(engine, &thread, &id.prompt_id, false).await? => {}
        pb::PromptState::Cancelled => {}
        _ => return Err(EngineError::internal("Chief recovery", "a delivery has no matching turn")),
    }
    let key = id.clone();
    engine
        .store_blocking(move |engine| engine.store(|store| store.finish_chief_notice(&key)))
        .await?;
    Ok(None)
}

pub(super) async fn reconcile(engine: &Engine) -> Result<(), EngineError> {
    let ids = engine
        .store_blocking(|engine| engine.store(|store| store.chief_notice_ids()))
        .await?;
    for id in ids {
        match pending(engine, &id, false).await {
            Ok(Some((thread, line))) => {
                // queue_chief_wake checks its target against the store.
                engine
                    .store_blocking(move |engine| {
                        engine.queue_chief_wake(&thread, &line, Some(id));
                        Ok(())
                    })
                    .await?;
            }
            Ok(None) => {}
            Err(error) => tracing::warn!(code = ?error.code, "a Chief notice could not be verified"),
        }
    }
    Ok(())
}

pub(super) async fn deliver(engine: &Engine, thread_id: &str, id: ChiefNoticeId) {
    let send = async {
        let Some((thread, line)) = pending(engine, &id, true).await? else {
            return Ok::<(), EngineError>(());
        };
        if thread != thread_id || engine.registry().is_shutting_down() || engine.chats_stopping() {
            return Ok(());
        }
        let mut ready = false;
        engine.registry().publish(|snapshot| {
            ready = snapshot.chats.iter().any(|chat| chat.chat_id == thread && !wake::busy(chat));
            None
        });
        if ready {
            let prompt = pb::SendPrompt {
                steer: false,
                prompt_id: id.prompt_id,
                chat_id: thread,
                blocks: vec![pb::PromptBlock {
                    block: Some(Block::Text(line)),
                }],
            };
            engine.send_prompt_as(prompt, AUTHOR_BASTION).await?;
        }
        Ok(())
    };
    // A failed send may already have been accepted. Check the same prompt
    // before retrying, even when the transient buffer has since filled up.
    match send.await {
        Ok(()) => changed(engine),
        Err(error) => tracing::warn!(code = ?error.code, "a Chief delivery is unconfirmed"),
    }
}

/// A diagnostic never changes a plan, sends a prompt or kills a session.
#[derive(Clone)]
struct Watch {
    chat_id: String,
    last_seq: u64,
    message: &'static str,
    since: Instant,
    seen: Instant,
}

fn condition(chat: &pb::Chat, tool: bool) -> Option<&'static str> {
    use pb::SessionState as S;
    if tool || chat.pending_approvals != 0 || chat.retry.is_some() {
        return None;
    }
    match chat.state() {
        S::RequiresAction | S::Compacting | S::LimitWait | S::Unspecified => None,
        S::Starting => Some("Worker setup has not finished. Check the start steps."),
        S::Exited => Some("The worker session ended. Check the chat before resuming."),
        S::Idle => Some("Delivery has not been confirmed. Inspect the worker queue."),
        S::Running if chat.queued > 0 => None,
        S::Running => Some("No recent worker activity. Inspect the chat before intervening."),
    }
}

impl Watch {
    fn update(previous: Option<Self>, chat: &pb::Chat, message: &'static str, now: Instant) -> Self {
        match previous {
            Some(last)
                if last.chat_id == chat.chat_id
                    && last.last_seq == chat.last_seq
                    && last.message == message
                    && now.saturating_duration_since(last.seen) <= PLAN_RECHECK + CHIEF_WAKE_QUIET =>
            {
                Self { seen: now, ..last }
            }
            _ => Self {
                chat_id: chat.chat_id.clone(),
                last_seq: chat.last_seq,
                message,
                since: now,
                seen: now,
            },
        }
    }

    fn warning(&self, chat: &pb::Chat) -> Option<&'static str> {
        (self.seen.saturating_duration_since(self.since) >= CHIEF_QUESTION_WAIT
            && self.chat_id == chat.chat_id
            && self.last_seq == chat.last_seq
            && condition(chat, false) == Some(self.message))
        .then_some(self.message)
    }
}

async fn observe_workers(engine: &Engine) {
    let mut active = match engine.store_blocking(super::worker_report::running_direct).await {
        Ok(active) => active,
        Err(error) => {
            tracing::warn!(code = ?error.code, "direct worker activity is unavailable");
            Vec::new()
        }
    };
    engine.registry().publish(|snapshot| {
        for plan in &snapshot.plans {
            if !plan.requires_worker_reports || plan.state() != pb::PlanState::Running {
                continue;
            }
            for lane in &plan.lanes {
                if lane.state() != pb::PlanLaneState::Running {
                    continue;
                }
                for task in &lane.tasks {
                    if task.state() == pb::PlanTaskState::Running
                        && let Some(a) = &task.attempt
                        && a.ended_ms == 0
                        && !a.prompt_id.is_empty()
                    {
                        active.push((lane.chat_id.clone(), a.prompt_id.clone()));
                    }
                }
            }
        }
        None
    });
    let mut next = HashMap::new();
    let watches = &engine.inner.chief.recovery.watches;
    for (chat_id, prompt_id) in active {
        let Some((chat, message)) = worker_condition(engine, &chat_id) else {
            continue;
        };
        let prior = lock(watches).get(&prompt_id).cloned();
        next.insert(prompt_id, Watch::update(prior, &chat, message, Instant::now()));
    }
    *lock(watches) = next;
}

fn worker_condition(engine: &Engine, chat_id: &str) -> Option<(pb::Chat, &'static str)> {
    match engine.worker_activity(chat_id) {
        Ok(Some((chat, tool))) => condition(&chat, tool).map(|message| (chat, message)),
        Ok(None) => None,
        Err(error) => {
            tracing::warn!(%error, "Worker activity could not be checked");
            None
        }
    }
}

impl Engine {
    pub(crate) fn chief_worker_warning(&self, prompt_id: &str) -> Option<String> {
        let watch = lock(&self.inner.chief.recovery.watches).get(prompt_id)?.clone();
        let (chat, _) = worker_condition(self, &watch.chat_id)?;
        watch.warning(&chat).map(str::to_owned)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e4802_silence_never_counts_owner_waits_active_tools_sleep_or_progress() {
        let mut chat = pb::Chat {
            state: pb::SessionState::Running as i32,
            ..Default::default()
        };
        let Some(message) = condition(&chat, false) else {
            panic!("expected an observable session")
        };
        let now = Instant::now();
        let first = Watch::update(None, &chat, message, now);
        assert_eq!(first.warning(&chat), None);
        let late = Watch::update(Some(first), &chat, message, now + CHIEF_QUESTION_WAIT);
        assert_eq!(late.warning(&chat), Some(message));
        chat.last_seq += 1;
        assert_eq!(late.warning(&chat), None);
        let progressed = Watch::update(Some(late), &chat, message, now + CHIEF_QUESTION_WAIT);
        assert_eq!(progressed.warning(&chat), None);
        let slept = Watch::update(
            Some(progressed),
            &chat,
            message,
            now + CHIEF_QUESTION_WAIT + PLAN_RECHECK + CHIEF_QUESTION_WAIT,
        );
        assert_eq!(slept.warning(&chat), None);
        assert_eq!(condition(&chat, true), None);
        for state in [
            pb::SessionState::RequiresAction,
            pb::SessionState::Compacting,
            pb::SessionState::LimitWait,
        ] {
            chat.state = state as i32;
            assert_eq!(condition(&chat, false), None);
        }
    }
}
