//! A chart is transient and belongs to the revision that requested it.
mod common;

use bastion_core::limits::{HABIT_BUCKET_MS, HABIT_PAST_MS};
use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, change_habit::Action, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;

fn activity(revision: &str) -> Body {
    Body::ReadHabitActivity(pb::ReadHabitActivity {
        expected_revision: revision.into(),
    })
}

#[tokio::test]
async fn e4095_activity_is_current_and_never_advances_or_rewrites_the_schedule() -> Result<(), Box<dyn std::error::Error>> {
    let w = EngineWorld::new("").await;
    let other = EngineWorld::new("").await;
    let Ok(Outcome::HabitActivity(first)) = w.run(activity("")).await else {
        return Err("activity of a new engine was not available".into());
    };
    assert!(first.revision.is_empty());
    assert_eq!(first.calls, vec![0; (HABIT_PAST_MS / HABIT_BUCKET_MS) as usize]);
    assert!(first.checked_ms >= HABIT_PAST_MS);
    let path = w.main("Calendar");
    tokio::fs::create_dir_all(&path).await?;
    let project = w.open(&path).await;
    let draft = pb::HabitDraft {
        habit_id: new_id(),
        project_id: project.project_id,
        project_name: project.name,
        project_created_ms: project.created_ms,
        name: "Weekly activity".into(),
        note: String::new(),
    };
    let create = Body::ChangeHabit(pb::ChangeHabit {
        expected_revision: String::new(),
        action: Some(Action::Create(draft)),
    });
    assert!(matches!(w.run(create).await, Ok(Outcome::Done(_))));
    assert!(w.run(activity("")).await.is_err());
    let list = Body::ListHabits(pb::ListHabits {});
    let Ok(Outcome::HabitBook(before)) = w.run(list.clone()).await else {
        return Err("missing schedule".into());
    };
    assert!(other.run(activity(&before.revision)).await.is_err());
    let Ok(Outcome::HabitActivity(snapshot)) = w.run(activity(&before.revision)).await else {
        return Err("missing chart".into());
    };
    assert_eq!(snapshot.revision, before.revision);
    assert_eq!(snapshot.calls, first.calls);
    let Ok(Outcome::HabitBook(after)) = w.run(list).await else {
        return Err("missing schedule after the read".into());
    };
    assert_eq!(before.habits, after.habits);
    assert_eq!(before.revision, after.revision);
    Ok(())
}

#[tokio::test]
async fn e4095_activity_rejects_cli_and_old_protocols() {
    let w = EngineWorld::new("").await;
    let command = pb::Command {
        command_id: new_id(),
        body: Some(activity("")),
    };
    assert!(check_command(1, &command).is_err());
    assert!(check_command(2, &command).is_ok());
    let cli = Caller {
        device_id: CLI_DEVICE_ID.into(),
        ..Default::default()
    };
    let reply = w.engine.execute_from(command, &cli).await;
    assert!(matches!(reply.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
}
