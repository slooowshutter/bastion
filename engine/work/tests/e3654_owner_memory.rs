mod common;

use std::os::unix::fs::PermissionsExt;

use bastion_core::limits::{IDEA_LIST_BYTES, IDEA_TEXT_MAX_BYTES};
use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{
    self, ErrorCode, OwnerMemories, OwnerMemory, OwnerMemoryKind, change_owner_memory::Action, command::Body,
    command_result::Result as Outcome,
};
use bastion_term::registry::{Caller, Upper};
use common::engine_world::EngineWorld;
use tokio::fs;

fn note(words: &str) -> OwnerMemory {
    OwnerMemory {
        memory_id: new_id(),
        words: words.into(),
        kind: OwnerMemoryKind::Fact.into(),
        learned_ms: 0,
    }
}

fn read() -> Body {
    Body::ListOwnerMemories(Default::default())
}

fn change(book: &OwnerMemories, action: Action) -> Body {
    Body::ChangeOwnerMemory(pb::ChangeOwnerMemory {
        expected_revision: book.revision.clone(),
        action: Some(action),
        after_id: String::new(),
    })
}

async fn notes(w: &EngineWorld) -> OwnerMemories {
    let Ok(Outcome::OwnerMemories(list)) = w.run(read()).await else {
        panic!("no memory list")
    };
    list
}

#[tokio::test]
async fn e3654_explicit_edits_survive_restart_and_forget_does_not_store_a_second_copy() -> Result<(), std::io::Error> {
    let mut w = EngineWorld::new("").await;
    let empty = notes(&w).await;
    assert_eq!(empty, OwnerMemories::default());
    let mut first = note("  Keep\r\nthis line.  ");
    let id = new_id();
    let request = change(&empty, Action::Remember(first.clone()));
    assert!(matches!(w.run_with(&id, request.clone()).await, Ok(Outcome::Done(_))));
    let one = notes(&w).await;
    assert!(is_valid_id(&one.revision) && one.entries.len() == 1);
    let at = one.entries[0].learned_ms;
    assert!(at > 0);
    assert_eq!(one.entries[0].words, "Keep this line.");
    let path = w.top.join("root/state/owner-memories.pb");
    assert_eq!(fs::metadata(&path).await?.permissions().mode() & 0o777, 0o600);
    first.kind = OwnerMemoryKind::Decision.into();
    first.words = "Revised café".into();
    assert!(matches!(
        w.run(change(&one, Action::Revise(first.clone()))).await,
        Ok(Outcome::Done(_))
    ));
    w.restart(false).await;
    let edited = notes(&w).await;
    assert_eq!(edited.entries[0].words, first.words);
    assert_eq!(edited.entries[0].learned_ms, at);
    assert_eq!(edited.entries[0].kind(), OwnerMemoryKind::Decision);
    assert!(matches!(
        w.run(change(&edited, Action::ForgetId(first.memory_id.clone()))).await,
        Ok(Outcome::Done(_))
    ));
    assert!(matches!(w.run_with(&id, request).await, Ok(Outcome::Done(_))));
    assert!(notes(&w).await.entries.is_empty());
    assert!(
        !fs::read(path)
            .await?
            .windows(first.words.len())
            .any(|bytes| bytes == first.words.as_bytes())
    );
    Ok(())
}

#[tokio::test]
async fn e3654_current_revision_required_for_each_edit_and_undo_position() {
    let w = EngineWorld::new("").await;
    let empty = notes(&w).await;
    let edit = || change(&empty, Action::Remember(note("One writer")));
    let (a, b) = tokio::join!(w.run(edit()), w.run(edit()));
    assert!(matches!((a,b), (Ok(Outcome::Done(_)),Err(e)) | (Err(e),Ok(Outcome::Done(_))) if e.code() == ErrorCode::FailedPrecondition));
    let before = notes(&w).await;
    assert_eq!(before.entries.len(), 1);
    let mut existing = before.entries[0].clone();
    existing.learned_ms = 0;
    assert!(matches!(w.run(change(&before, Action::Remember(existing.clone()))).await, Err(e) if e.code() == ErrorCode::AlreadyExists));
    let next = note("Newer");
    let insert = Body::ChangeOwnerMemory(pb::ChangeOwnerMemory {
        expected_revision: before.revision.clone(),
        after_id: existing.memory_id.clone(),
        action: Some(Action::Remember(next.clone())),
    });
    assert!(w.run(insert).await.is_ok());
    let after = notes(&w).await;
    assert_eq!(after.entries[0].memory_id, existing.memory_id);
    assert_eq!(after.entries[1].memory_id, next.memory_id);
    assert!(
        matches!(w.run(change(&before,Action::ForgetId(existing.memory_id))).await, Err(e) if e.code() == ErrorCode::FailedPrecondition)
    );
    assert_eq!(notes(&w).await, after);
}

#[tokio::test]
async fn e3654_only_valid_owner_actions_over_the_new_protocol_reach_private_storage() {
    let w = EngineWorld::new("").await;
    let empty = notes(&w).await;
    for body in [read(), change(&empty, Action::Remember(note("A fact")))] {
        let request = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        assert!(check_command(1, &request).is_err());
        assert!(check_command(2, &request).is_ok());
        let caller = Caller {
            device_id: CLI_DEVICE_ID.into(),
            ..Default::default()
        };
        let result = w.engine.execute_from(request, &caller).await;
        assert!(matches!(result.result, Some(Outcome::Error(e)) if e.code() == ErrorCode::FailedPrecondition));
    }
    for invalid in [
        note(" \n "),
        note("one\u{0}two"),
        note(&"x".repeat(IDEA_TEXT_MAX_BYTES + 1)),
        OwnerMemory {
            kind: i32::MAX,
            ..note("invalid")
        },
        OwnerMemory {
            memory_id: "bad".into(),
            ..note("invalid")
        },
        OwnerMemory {
            learned_ms: 1,
            ..note("invalid")
        },
    ] {
        assert!(matches!(w.run(change(&empty, Action::Remember(invalid))).await, Err(e) if e.code() == ErrorCode::InvalidArgument));
    }
    assert_eq!(notes(&w).await, empty);
}

#[tokio::test]
async fn e3654_corrupt_newer_or_linked_files_are_never_overwritten() -> Result<(), std::io::Error> {
    let w = EngineWorld::new("").await;
    let empty = notes(&w).await;
    let path = w.top.join("root/state/owner-memories.pb");
    let edit = || change(&empty, Action::Remember(note("do not write")));
    for bytes in [vec![], vec![0x0a, 0xff], vec![0; IDEA_LIST_BYTES + 1]] {
        fs::write(&path, &bytes).await?;
        fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).await?;
        assert!(w.run(read()).await.is_err());
        assert!(w.run(edit()).await.is_err());
        assert_eq!(fs::read(&path).await?, bytes);
    }
    fs::remove_file(&path).await?;
    let target = w.top.join("elsewhere");
    fs::write(&target, "private file").await?;
    fs::symlink(&target, &path).await?;
    assert!(w.run(read()).await.is_err());
    assert!(w.run(edit()).await.is_err());
    assert!(fs::symlink_metadata(&path).await?.is_symlink());
    assert_eq!(fs::read(&target).await?, b"private file");
    Ok(())
}

#[tokio::test]
async fn e3654_whole_book_budget_and_future_fields_are_preserved() -> Result<(), std::io::Error> {
    use prost::Message;
    let w = EngineWorld::new("").await;
    let path = w.top.join("root/state/owner-memories.pb");
    let mut list = OwnerMemories {
        revision: new_id(),
        entries: Vec::new(),
    };
    let long = "x".repeat(IDEA_TEXT_MAX_BYTES);
    loop {
        list.entries.push(OwnerMemory {
            learned_ms: 1,
            ..note(&long)
        });
        if list.encoded_len() > IDEA_LIST_BYTES {
            list.entries.pop();
            break;
        }
    }
    let mut bytes = list.encode_to_vec();
    fs::write(&path, &bytes).await?;
    fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).await?;
    assert_eq!(notes(&w).await.entries.len(), list.entries.len());
    let insert = change(&list, Action::Remember(note(&long)));
    assert!(matches!(w.run(insert).await, Err(e) if e.code() == ErrorCode::LimitExceeded));
    assert_eq!(fs::read(&path).await?, bytes);
    bytes.extend([0x18, 0x01]);
    fs::write(&path, &bytes).await?;
    assert!(w.run(read()).await.is_err());
    assert!(
        w.run(change(&list, Action::ForgetId(list.entries[0].memory_id.clone())))
            .await
            .is_err()
    );
    assert_eq!(fs::read(&path).await?, bytes);
    Ok(())
}
