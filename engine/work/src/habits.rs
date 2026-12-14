//! Read-only weekly reports. The engine executes a fixed aggregate, never the owner's words.

use std::collections::HashSet;
use std::sync::{Arc, Weak, atomic::Ordering};

use base64::{Engine as _, engine::general_purpose::STANDARD};
use bastion_core::{
    EngineError,
    limits::{
        HABIT_CHECK_EVERY, HABIT_EPOCH_MS, HABIT_HISTORY, HABIT_MAX, HABIT_UPCOMING, HABIT_WEEK_MS, IDEA_LIST_BYTES, IDEA_TEXT_MAX_BYTES,
        NAME_MAX_CHARS,
    },
};
use bastion_protocol::{
    ids::{is_valid_id, new_id},
    pb::{ChangeHabit, Habit, HabitActivity, HabitBook, HabitDraft, HabitRun, change_habit::Action},
};
use bastion_store::{Result as StoreResult, Store, StoreError};
use prost::Message;

use crate::engine::{Engine, Inner, now_ms};

const KEY: &str = "habits.v1";

pub(crate) fn start(engine: &Engine) {
    tokio::spawn(clock(Arc::downgrade(&engine.inner)));
}

async fn clock(engine: Weak<Inner>) {
    let mut timer = tokio::time::interval(HABIT_CHECK_EVERY);
    timer.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    loop {
        timer.tick().await;
        let Some(inner) = engine.upgrade() else { return };
        // At startup the deadline is zero. With nothing armed the clock never touches the store.
        if inner.next_habit.load(Ordering::Acquire) <= now_ms() {
            let engine = Engine { inner };
            if let Err(error) = engine.store_blocking(Engine::check_habits).await {
                tracing::warn!(%error, "could not check scheduled project reports");
            }
        }
    }
}

impl Engine {
    fn check_habits(&self) -> Result<(), EngineError> {
        self.store(|store| {
            let now = now_ms();
            let mut book = read(store)?;
            if advance(store, &mut book, now)? {
                save(store, &mut book)?;
            }
            self.track_habits(&book);
            Ok(())
        })
    }

    // Only while holding the store lock, so the latest writer wins.
    fn track_habits(&self, book: &HabitBook) {
        let next = book.habits.iter().map(|h| h.next_ms).filter(|n| *n > 0).min().unwrap_or(u64::MAX);
        self.inner.next_habit.store(next, Ordering::Release);
    }

    pub(crate) fn list_habits(&self) -> Result<HabitBook, EngineError> {
        self.store(|store| {
            let mut book = read(store)?;
            book.checked_ms = now_ms();
            Ok(book)
        })
    }

    pub(crate) fn read_habit_activity(&self, expected_revision: &str) -> Result<HabitActivity, EngineError> {
        self.store(|store| {
            let revision = read(store)?.revision;
            if revision != expected_revision {
                return Err(stale());
            }
            let checked_ms = now_ms();
            let calls = store.habit_activity(checked_ms)?;
            Ok(HabitActivity {
                revision,
                checked_ms,
                calls,
            })
        })
    }

    pub(crate) fn change_habit(&self, change: ChangeHabit) -> Result<(), EngineError> {
        self.store(|store| {
            let mut book = read(store)?;
            apply(store, &mut book, change, now_ms())?;
            save(store, &mut book)?;
            self.track_habits(&book);
            Ok(())
        })
    }
}

fn corrupt() -> StoreError {
    StoreError::Corrupt("the saved project reports are damaged or from a newer engine".into())
}

fn stale() -> StoreError {
    StoreError::Refused("the habits or project changed, refresh before trying again".into())
}

fn read(store: &Store) -> StoreResult<HabitBook> {
    let Some(encoded) = store.engine_value(KEY)? else {
        return Ok(HabitBook::default());
    };
    if encoded.len() > base64::encoded_len(IDEA_LIST_BYTES, true).ok_or_else(corrupt)? {
        return Err(corrupt());
    }
    let bytes = STANDARD.decode(encoded).map_err(|_| corrupt())?;
    if bytes.len() > IDEA_LIST_BYTES {
        return Err(corrupt());
    }
    let book = HabitBook::decode(bytes.as_slice()).map_err(|_| corrupt())?;
    if !valid(&book) || book.encode_to_vec() != bytes {
        return Err(corrupt());
    }
    Ok(book)
}

fn save(store: &Store, book: &mut HabitBook) -> StoreResult<()> {
    book.revision = new_id();
    if !valid(book) {
        return Err(corrupt());
    }
    if book.encoded_len() > IDEA_LIST_BYTES {
        return Err(StoreError::Full("the habits list is full".into()));
    }
    store.set_engine_value(KEY, &STANDARD.encode(book.encode_to_vec()))
}

fn clean(text: &str) -> bool {
    text.trim() == text
        && !text.chars().any(|c| {
            c.is_control() || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
}

fn valid_task(task: &HabitDraft) -> bool {
    is_valid_id(&task.habit_id)
        && is_valid_id(&task.project_id)
        && timestamp(task.project_created_ms)
        && [&task.project_name, &task.name]
            .into_iter()
            .all(|text| !text.is_empty() && text.chars().count() <= NAME_MAX_CHARS && clean(text))
        && task.note.len() <= IDEA_TEXT_MAX_BYTES
        && clean(&task.note)
}

fn timestamp(ms: u64) -> bool {
    ms > 0 && i64::try_from(ms).is_ok()
}

fn slot(ms: u64) -> bool {
    timestamp(ms) && ms >= HABIT_EPOCH_MS && (ms - HABIT_EPOCH_MS).is_multiple_of(HABIT_WEEK_MS)
}

fn upcoming(habit: &Habit, at: u64) -> bool {
    habit.next_ms != 0 && slot(at) && at >= habit.next_ms && (at - habit.next_ms) / HABIT_WEEK_MS < HABIT_UPCOMING as u64
}

fn valid_run(run: &HabitRun) -> bool {
    timestamp(run.ran_ms)
        && run.to_ms >= HABIT_WEEK_MS
        && run.from_ms == run.to_ms - HABIT_WEEK_MS
        && if run.manual {
            run.to_ms == run.ran_ms
        } else {
            slot(run.to_ms) && run.to_ms <= run.ran_ms
        }
        && [run.workspaces, run.turns, run.calls].into_iter().all(|n| i64::try_from(n).is_ok())
        && (run.turns == 0 || run.chats != 0)
        && run.chats <= run.turns
        && run.failed_turns <= run.turns
        && run.failed_calls <= run.calls
        && (run.workspaces != 0 || (run.turns == 0 && run.calls == 0))
}

fn valid(book: &HabitBook) -> bool {
    let mut ids = HashSet::new();
    book.checked_ms == 0
        && is_valid_id(&book.revision)
        && book.habits.len() <= HABIT_MAX
        && book.habits.iter().all(|habit| {
            let Some(task) = &habit.task else { return false };
            valid_task(task)
                && ids.insert(&task.habit_id)
                && timestamp(habit.created_ms)
                && (habit.last_slot_ms == 0 || (slot(habit.last_slot_ms) && habit.last_slot_ms > habit.created_ms))
                && (habit.next_ms == 0 || (slot(habit.next_ms) && habit.next_ms > habit.created_ms.max(habit.last_slot_ms)))
                && habit.skipped_ms.windows(2).all(|pair| pair[0] < pair[1])
                && habit.skipped_ms.iter().all(|&at| upcoming(habit, at))
                && habit.history.len() <= HABIT_HISTORY
                && habit.history.iter().all(valid_run)
                && {
                    let mut before = habit.last_slot_ms.saturating_add(1);
                    habit.history.iter().filter(|r| !r.manual).all(|run| {
                        let valid = run.to_ms > habit.created_ms && run.to_ms < before;
                        before = run.to_ms;
                        valid
                    })
                }
        })
}

fn next_after(now: u64) -> StoreResult<u64> {
    let next = now
        .checked_sub(HABIT_EPOCH_MS)
        .and_then(|elapsed| now.checked_add(HABIT_WEEK_MS - elapsed % HABIT_WEEK_MS))
        .filter(|&value| timestamp(value));
    next.ok_or_else(|| StoreError::Refused("check the engine clock before scheduling a report".into()))
}

fn current(store: &Store, task: &HabitDraft) -> StoreResult<bool> {
    Ok(store
        .project(&task.project_id)?
        .is_some_and(|p| !p.chief && p.created_ms == task.project_created_ms))
}

fn record(store: &Store, habit: &mut Habit, now: u64, scheduled: Option<u64>) -> StoreResult<()> {
    let task = habit.task.as_ref().ok_or_else(corrupt)?;
    let to = scheduled.unwrap_or(now);
    let from = to.checked_sub(HABIT_WEEK_MS).ok_or_else(stale)?;
    let mut run = store.habit_report(&task.project_id, task.project_created_ms, from, to)?;
    run.ran_ms = now;
    run.manual = scheduled.is_none();
    habit.history.insert(0, run);
    habit.history.truncate(HABIT_HISTORY);
    Ok(())
}

fn pause(habit: &mut Habit) {
    habit.next_ms = 0;
    habit.skipped_ms.clear();
}

fn advance(store: &Store, book: &mut HabitBook, now: u64) -> StoreResult<bool> {
    let mut changed = false;
    for habit in &mut book.habits {
        if habit.next_ms == 0 || habit.next_ms > now {
            continue;
        }
        changed = true;
        let task = habit.task.as_ref().ok_or_else(corrupt)?;
        if !current(store, task)? {
            pause(habit);
            continue;
        }
        let next = next_after(now)?;
        let at = next - HABIT_WEEK_MS;
        if !habit.skipped_ms.contains(&at) {
            record(store, habit, now, Some(at))?;
        }
        habit.last_slot_ms = at;
        habit.next_ms = next;
        habit.skipped_ms.retain(|&time| time >= next);
    }
    Ok(changed)
}

fn apply(store: &Store, book: &mut HabitBook, change: ChangeHabit, now: u64) -> StoreResult<()> {
    if change.expected_revision != book.revision {
        return Err(stale());
    }
    let Some(action) = change.action else {
        return Err(StoreError::Invalid("choose a habit action".into()));
    };
    let id = match &action {
        Action::Create(draft) => {
            if draft.note.len() > IDEA_TEXT_MAX_BYTES {
                return Err(StoreError::Full("shorten the habit note".into()));
            }
            if draft.name.chars().chain(draft.note.chars()).any(char::is_control) {
                return Err(StoreError::Invalid("remove control characters from the habit".into()));
            }
            let mut task = draft.clone();
            task.name = task.name.trim().to_owned();
            task.note = task.note.trim().to_owned();
            if !valid_task(&task) {
                return Err(StoreError::Invalid(
                    "check the habit and project names, note and identifiers".into(),
                ));
            }
            if book.habits.len() >= HABIT_MAX {
                return Err(StoreError::Full("the habits list is full".into()));
            }
            if book
                .habits
                .iter()
                .any(|h| h.task.as_ref().is_some_and(|d| d.habit_id == task.habit_id))
                || !store
                    .project(&task.project_id)?
                    .is_some_and(|p| !p.chief && p.created_ms == task.project_created_ms && p.name == task.project_name)
            {
                return Err(stale());
            }
            book.habits.insert(
                0,
                Habit {
                    task: Some(task),
                    created_ms: now,
                    next_ms: next_after(now)?,
                    ..Default::default()
                },
            );
            return Ok(());
        }
        Action::Pause(id) | Action::Resume(id) | Action::RunNow(id) | Action::Remove(id) => id,
        Action::Skip(slot) | Action::Restore(slot) => &slot.habit_id,
    };
    if !is_valid_id(id) {
        return Err(StoreError::Invalid("invalid habit identifier".into()));
    }
    let index = book
        .habits
        .iter()
        .position(|h| h.task.as_ref().is_some_and(|task| task.habit_id == *id))
        .ok_or_else(stale)?;
    if matches!(action, Action::Remove(_)) {
        book.habits.remove(index);
        return Ok(());
    }
    let habit = &mut book.habits[index];
    if matches!(action, Action::Pause(_)) && habit.next_ms != 0 {
        pause(habit);
        return Ok(());
    }
    if !current(store, habit.task.as_ref().ok_or_else(corrupt)?)? {
        return Err(stale());
    }

    match action {
        Action::RunNow(_) => record(store, habit, now, None)?,
        Action::Resume(_) if habit.next_ms == 0 => {
            let last = habit.last_slot_ms.max(habit.created_ms);
            habit.next_ms = next_after(now.max(last))?;
        }
        Action::Skip(slot) if slot.at_ms > now && upcoming(habit, slot.at_ms) => {
            let at = habit.skipped_ms.binary_search(&slot.at_ms).err().ok_or_else(stale)?;
            habit.skipped_ms.insert(at, slot.at_ms);
        }
        Action::Restore(slot) if slot.at_ms > now && upcoming(habit, slot.at_ms) => {
            let at = habit.skipped_ms.binary_search(&slot.at_ms).map_err(|_| stale())?;
            habit.skipped_ms.remove(at);
        }
        _ => return Err(stale()),
    }
    Ok(())
}

#[cfg(test)]
mod tests;
