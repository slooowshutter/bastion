use super::*;
use bastion_protocol::pb::{HabitSlot, ProjectKind};
use bastion_store::ProjectRow;

fn fixture() -> StoreResult<(Store, HabitDraft)> {
    let store = Store::open_in_memory(1_000)?;
    let task = HabitDraft {
        habit_id: new_id(),
        project_id: new_id(),
        project_created_ms: 2_000,
        project_name: "Calendar".into(),
        name: "Weekly activity".into(),
        note: "Check failed calls".into(),
    };
    store.insert_project(&ProjectRow {
        project_id: task.project_id.clone(),
        name: task.project_name.clone(),
        organization_id: store.first_organization_id()?,
        kind: ProjectKind::Git,
        origin_url: String::new(),
        main_path: "/fixture".into(),
        settings: Default::default(),
        branch_prefix: String::new(),
        created_ms: task.project_created_ms,
        chief: false,
    })?;
    Ok((store, task))
}

fn change(store: &Store, book: &mut HabitBook, action: Action, now: u64) -> StoreResult<()> {
    apply(
        store,
        book,
        ChangeHabit {
            expected_revision: book.revision.clone(),
            action: Some(action),
        },
        now,
    )?;
    save(store, book)
}

#[test]
fn e4059_clock_keeps_the_latest_due_week_without_repeat_after_reopening() -> StoreResult<()> {
    let (store, task) = fixture()?;
    let mut book = read(&store)?;
    let first = HABIT_EPOCH_MS + HABIT_WEEK_MS;
    change(&store, &mut book, Action::Create(task.clone()), first)?;
    let due = first + HABIT_WEEK_MS;
    assert_eq!(book.habits[0].next_ms, due);
    assert!(!advance(&store, &mut book, due - 1)?);
    let at = due + HABIT_WEEK_MS * 3;
    assert!(advance(&store, &mut book, at + 1)?);
    save(&store, &mut book)?;
    let mut reopened = read(&store)?;
    assert!(!advance(&store, &mut reopened, at)?);
    assert!(!advance(&store, &mut reopened, due)?);
    assert_eq!(reopened, book);
    let habit = &reopened.habits[0];
    assert_eq!(habit.next_ms, at + HABIT_WEEK_MS);
    assert_eq!(
        habit.history,
        [HabitRun {
            from_ms: at - HABIT_WEEK_MS,
            to_ms: at,
            ran_ms: at + 1,
            ..Default::default()
        }]
    );
    change(&store, &mut reopened, Action::Pause(task.habit_id.clone()), at + 2)?;
    assert!(!advance(&store, &mut reopened, at + HABIT_WEEK_MS)?);
    change(&store, &mut reopened, Action::Resume(task.habit_id), due)?;
    assert_eq!(reopened.habits[0].next_ms, at + HABIT_WEEK_MS);
    Ok(())
}

#[test]
fn e4059_independent_skips_and_manual_reports_keep_the_clock() -> StoreResult<()> {
    let (store, task) = fixture()?;
    let mut book = read(&store)?;
    let now = HABIT_EPOCH_MS + HABIT_WEEK_MS;
    change(&store, &mut book, Action::Create(task.clone()), now)?;
    let first = now + HABIT_WEEK_MS;
    let slot = |index: u64| HabitSlot {
        habit_id: task.habit_id.clone(),
        at_ms: first + index * HABIT_WEEK_MS,
    };
    for index in [1, 0] {
        change(&store, &mut book, Action::Skip(slot(index)), now)?;
    }
    assert!(change(&store, &mut book, Action::Skip(slot(1)), now).is_err());
    assert!(change(&store, &mut book, Action::Skip(slot(HABIT_UPCOMING as u64)), now).is_err());
    change(&store, &mut book, Action::Restore(slot(1)), now)?;
    assert!(advance(&store, &mut book, first)?);
    assert!(book.habits[0].history.is_empty());
    assert_eq!(book.habits[0].next_ms, slot(1).at_ms);
    assert!(advance(&store, &mut book, slot(1).at_ms)?);
    assert_eq!(book.habits[0].history.len(), 1);
    change(&store, &mut book, Action::Pause(task.habit_id.clone()), slot(1).at_ms)?;
    for index in 0..=HABIT_HISTORY {
        change(
            &store,
            &mut book,
            Action::RunNow(task.habit_id.clone()),
            slot(1).at_ms + index as u64,
        )?;
    }
    assert_eq!(book.habits[0].next_ms, 0);
    assert_eq!(book.habits[0].history.len(), HABIT_HISTORY);
    assert!(book.habits[0].history.iter().all(|run| run.manual));
    assert_eq!(book.habits[0].history[0].ran_ms, slot(1).at_ms + HABIT_HISTORY as u64);
    change(&store, &mut book, Action::Resume(task.habit_id.clone()), now)?;
    assert_eq!(book.habits[0].next_ms, slot(2).at_ms);
    change(&store, &mut book, Action::Remove(task.habit_id.clone()), slot(2).at_ms)?;
    assert!(read(&store)?.habits.is_empty());
    Ok(())
}

#[test]
fn e4059_malformed_state_or_wrong_project_never_replaces_a_book() -> StoreResult<()> {
    let (store, task) = fixture()?;
    let now = HABIT_EPOCH_MS + HABIT_WEEK_MS;
    let mut book = read(&store)?;
    for index in 0..6 {
        let mut bad = task.clone();
        match index {
            0 => bad.name = " ".into(),
            1 => bad.name = "a".repeat(NAME_MAX_CHARS + 1),
            2 => bad.project_created_ms += 1,
            3 => bad.project_name = "Different".into(),
            4 => bad.note = "a".repeat(IDEA_TEXT_MAX_BYTES + 1),
            _ => bad.name = "a\u{202e}b".into(),
        }
        assert!(change(&store, &mut book, Action::Create(bad), now).is_err());
    }
    assert!(read(&store)?.habits.is_empty());
    change(&store, &mut book, Action::Create(task), now)?;
    for i in 0..5 {
        let mut bad = book.clone();
        match i {
            0 => bad.checked_ms = now,
            1 => bad.habits[0].next_ms += 1,
            2 => bad.habits[0].skipped_ms.push(now),
            3 => bad.habits.push(bad.habits[0].clone()),
            _ => bad.habits[0].history.push(HabitRun::default()),
        }
        store.set_engine_value(KEY, &STANDARD.encode(bad.encode_to_vec()))?;
        assert!(read(&store).is_err());
    }
    store.set_engine_value(KEY, "invalid!")?;
    assert!(read(&store).is_err());
    assert_eq!(store.engine_value(KEY)?.as_deref(), Some("invalid!"));
    Ok(())
}

#[test]
fn e4059_missing_project_pauses_and_rollback_cannot_replay_skipped_week() -> StoreResult<()> {
    let (store, task) = fixture()?;
    let now = HABIT_EPOCH_MS + HABIT_WEEK_MS;
    let due = now + HABIT_WEEK_MS;
    let mut book = read(&store)?;
    assert!(next_after(0).is_err());
    assert!(next_after(i64::MAX as u64).is_err());
    let mut bad = task.clone();
    bad.name.push('\r');
    assert!(change(&store, &mut book, Action::Create(bad), now).is_err());
    change(&store, &mut book, Action::Create(task.clone()), now)?;
    let id = &task.habit_id;
    let skip = Action::Skip(HabitSlot {
        habit_id: id.clone(),
        at_ms: due,
    });
    assert!(change(&store, &mut book, skip.clone(), due).is_err());
    change(&store, &mut book, skip, now)?;
    assert!(advance(&store, &mut book, due)?);
    change(&store, &mut book, Action::Pause(id.clone()), due)?;
    change(&store, &mut book, Action::Resume(id.clone()), now)?;
    assert!(!advance(&store, &mut book, due)?);
    store.remove_project(&task.project_id)?;
    assert!(change(&store, &mut book, Action::RunNow(id.clone()), due).is_err());
    assert!(advance(&store, &mut book, due + HABIT_WEEK_MS)?);
    assert_eq!(book.habits[0].next_ms, 0);
    assert!(book.habits[0].history.is_empty());
    assert!(change(&store, &mut book, Action::Resume(id.clone()), due).is_err());
    change(&store, &mut book, Action::Remove(id.clone()), due)?;
    assert!(read(&store)?.habits.is_empty());
    Ok(())
}

#[test]
fn e4059_maximum_notes_and_history_leave_room_for_the_last_report() -> StoreResult<()> {
    let (store, mut task) = fixture()?;
    let mut book = read(&store)?;
    let now = HABIT_EPOCH_MS + HABIT_WEEK_MS;
    task.note = "a".repeat(IDEA_TEXT_MAX_BYTES);
    task.name = "🦀".repeat(NAME_MAX_CHARS);
    for _ in 0..HABIT_MAX {
        task.habit_id = new_id();
        change(&store, &mut book, Action::Create(task.clone()), now)?;
    }
    task.habit_id = new_id();
    assert!(matches!(
        change(&store, &mut book, Action::Create(task), now),
        Err(StoreError::Full(_))
    ));
    for week in 1..=HABIT_HISTORY {
        assert!(advance(&store, &mut book, now + week as u64 * HABIT_WEEK_MS)?);
    }
    save(&store, &mut book)?;
    assert!(read(&store)?.habits.iter().all(|h| h.history.len() == HABIT_HISTORY));
    assert!(book.encoded_len() <= IDEA_LIST_BYTES);
    Ok(())
}
