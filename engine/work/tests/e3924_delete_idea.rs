mod common;
mod support;

use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{DeleteIdea, ErrorCode, ReadIdea, SaveIdea, command::Body, command_result::Result as Outcome};
use support::{P4World, app, cli, local_app};

#[tokio::test(flavor = "multi_thread")]
async fn e3924_only_an_app_with_the_current_revision_can_delete_a_saved_idea() {
    let world = P4World::new().await;
    let mut save = SaveIdea {
        idea_id: new_id(),
        title: "Walk".into(),
        body: "Through the park".into(),
        source: "typed".into(),
        created_ms: 10,
        ..Default::default()
    };
    let phone = app();
    let mac = local_app();
    let mut target = DeleteIdea {
        idea_id: save.idea_id.clone(),
        created_ms: save.created_ms,
        edited_ms: 0,
    };
    let save_cmd = Body::SaveIdea(save.clone());
    let delete = Body::DeleteIdea(target.clone());
    assert!(matches!(world.exec(&phone, save_cmd.clone()).await, Ok(Outcome::Idea(_))));
    assert_eq!(world.refused(&cli(), delete.clone()).await.message, "Use the app.");
    for bad in [
        DeleteIdea {
            idea_id: "bad".into(),
            ..target.clone()
        },
        DeleteIdea {
            created_ms: 0,
            ..target.clone()
        },
        DeleteIdea {
            edited_ms: -1,
            ..target.clone()
        },
    ] {
        let refused = world.refused(&mac, Body::DeleteIdea(bad)).await;
        assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    }
    save.edited_ms = 25;
    save.title = "Hike".into();
    assert!(matches!(
        world.exec(&phone, Body::SaveIdea(save.clone())).await,
        Ok(Outcome::Idea(_))
    ));
    assert_eq!(world.refused(&mac, delete).await.code, ErrorCode::FailedPrecondition as i32);
    let read = Body::ReadIdea(ReadIdea { idea_id: save.idea_id });
    assert!(matches!(world.exec(&mac, read.clone()).await, Ok(Outcome::Idea(idea)) if idea.title == "Hike"));
    target.edited_ms = save.edited_ms;
    let delete = Body::DeleteIdea(target);
    assert!(matches!(world.exec(&mac, delete.clone()).await, Ok(Outcome::Done(_))));
    assert_eq!(world.refused(&phone, delete).await.code, ErrorCode::NotFound as i32);
    assert_eq!(world.refused(&phone, read).await.code, ErrorCode::NotFound as i32);
    assert_eq!(world.refused(&phone, save_cmd).await.code, ErrorCode::FailedPrecondition as i32);
}
