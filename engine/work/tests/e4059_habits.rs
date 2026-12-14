//! A stale view, another engine or an unpaired command cannot modify reports.
mod common;

use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, change_habit::Action, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;

fn list() -> Body {
    Body::ListHabits(pb::ListHabits {})
}

fn edit(revision: &str, action: Action) -> Body {
    Body::ChangeHabit(pb::ChangeHabit {
        expected_revision: revision.into(),
        action: Some(action),
    })
}

async fn read(world: &EngineWorld) -> pb::HabitBook {
    let Ok(Outcome::HabitBook(book)) = world.run(list()).await else {
        panic!("missing habit list");
    };
    assert!(book.checked_ms > 0);
    book
}

#[tokio::test]
async fn e4059_restart_replay_and_racing_changes_are_isolated() -> std::io::Result<()> {
    let mut w = EngineWorld::new("").await;
    let path = w.main("Calendar");
    std::fs::create_dir_all(&path)?;
    let project = w.open(&path).await;
    let draft = pb::HabitDraft {
        habit_id: new_id(),
        project_id: project.project_id,
        project_name: project.name,
        project_created_ms: project.created_ms,
        name: "Weekly activity".into(),
        note: "Check trends".into(),
    };
    assert!(read(&w).await.revision.is_empty());
    let create = edit("", Action::Create(draft.clone()));
    let other = EngineWorld::new("").await;
    assert!(other.run(create.clone()).await.is_err());
    let id = new_id();
    let result = w.run_with(&id, create.clone()).await;
    assert!(matches!(result, Ok(Outcome::Done(_))));
    let before = read(&w).await;
    assert!(!before.revision.is_empty());
    assert_eq!(before.habits.len(), 1);
    assert_eq!(before.habits[0].task.as_ref(), Some(&draft));
    assert!(before.habits[0].history.is_empty());
    assert!(w.run(create.clone()).await.is_err());
    let pause = edit(&before.revision, Action::Pause(draft.habit_id.clone()));
    let run = edit(&before.revision, Action::RunNow(draft.habit_id.clone()));
    let (a, b) = tokio::join!(w.run(pause), w.run(run));
    assert_ne!(a.is_ok(), b.is_ok());
    let after = read(&w).await;
    assert_ne!(after.revision, before.revision);
    assert_eq!(after.habits[0].history.len(), usize::from(b.is_ok()));
    assert_eq!(after.habits[0].next_ms == 0, a.is_ok());
    w.restart(false).await;
    assert_eq!(w.run_with(&id, create).await, result);
    let restored = read(&w).await;
    assert_eq!(restored.revision, after.revision);
    assert_eq!(restored.habits, after.habits);
    assert!(read(&other).await.habits.is_empty());
    let remove = Action::Remove(draft.habit_id);
    assert!(w.run(edit(&before.revision, remove.clone())).await.is_err());
    assert!(w.run(edit(&after.revision, remove)).await.is_ok());
    let empty = read(&w).await;
    assert!(empty.habits.is_empty());
    assert!(!empty.revision.is_empty());
    Ok(())
}

#[tokio::test]
async fn e4059_habits_are_only_for_paired_apps_on_protocol_two() {
    let w = EngineWorld::new("").await;
    for body in [list(), edit("", Action::RunNow(new_id()))] {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        assert!(check_command(1, &command).is_err());
        assert!(check_command(2, &command).is_ok());
        let cli = Caller {
            device_id: CLI_DEVICE_ID.into(),
            ..Default::default()
        };
        let result = w.engine.execute_from(command, &cli).await;
        assert!(matches!(result.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
    }
    assert!(read(&w).await.habits.is_empty());
}
