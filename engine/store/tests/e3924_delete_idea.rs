use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{Ask, DeleteIdea, Idea, PutIdeaPhoto};
use bastion_store::{Store, StoreError};

type Test = Result<(), Box<dyn std::error::Error>>;

fn idea() -> Idea {
    Idea {
        idea_id: new_id(),
        title: "Plan the day".into(),
        body: "Walk in the park".into(),
        source: "typed".into(),
        created_ms: 10,
        ..Default::default()
    }
}

fn target(idea: &Idea) -> DeleteIdea {
    DeleteIdea {
        idea_id: idea.idea_id.clone(),
        created_ms: idea.created_ms,
        edited_ms: idea.edited_ms,
    }
}

fn photo(idea: &Idea) -> PutIdeaPhoto {
    PutIdeaPhoto {
        photo_id: new_id(),
        idea_id: idea.idea_id.clone(),
        media_type: "image/jpeg".into(),
        width: 1,
        height: 1,
        data: vec![0xff, 0xd8, 0xff, 0xd9],
    }
}

#[test]
fn e3924_restart_never_recreates_an_idea_from_an_offline_save_or_photo() -> Test {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("store.sqlite");
    let store = Store::open(&path, 1)?;
    let mut item = idea();
    let mut other = idea();
    let active = photo(&item);
    let extra = photo(&item);
    let retained = photo(&other);
    item.photos.push(store.put_idea_photo(&active, "phone", 20)?);
    other.photos.push(store.put_idea_photo(&retained, "phone", 20)?);
    store.save_idea(&item, 21)?;
    store.save_idea(&other, 21)?;
    store.put_idea_photo(&extra, "phone", 22)?;
    store.delete_idea(&target(&item))?;
    drop(store);

    let store = Store::open(&path, 23)?;
    assert!(matches!(store.delete_idea(&target(&item)), Err(StoreError::NotFound(_))));
    assert!(store.idea(&item.idea_id)?.is_none());
    assert_eq!(store.list_ideas()?, vec![other]);
    assert!(store.idea_photo_data(&retained.photo_id)?.is_some());
    for input in [active, extra, photo(&item)] {
        assert!(store.idea_photo_data(&input.photo_id)?.is_none());
        assert!(matches!(store.put_idea_photo(&input, "phone", 24), Err(StoreError::Refused(_))));
    }
    item.photos.clear();
    for edit in [0, 40] {
        item.edited_ms = edit;
        assert!(matches!(store.save_idea(&item, 40), Err(StoreError::Refused(_))));
    }
    assert!(store.idea(&item.idea_id)?.is_none());
    Ok(())
}

#[test]
fn e3924_only_the_visible_revision_can_be_deleted_and_failure_rolls_back() -> Test {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("store.sqlite");
    let store = Store::open(&path, 1)?;
    let mut item = idea();
    let input = photo(&item);
    item.photos.push(store.put_idea_photo(&input, "phone", 20)?);
    let first = store.save_idea(&item, 21)?;
    item.edited_ms = 25;
    item.body = "Changed the plan".into();
    let latest = store.save_idea(&item, 26)?;
    let mut wrong_creation = target(&latest);
    wrong_creation.created_ms += 1;
    for stale in [target(&first), wrong_creation] {
        assert!(matches!(store.delete_idea(&stale), Err(StoreError::Refused(_))));
    }
    let sql = rusqlite::Connection::open(&path)?;
    sql.execute_batch("CREATE TRIGGER refuse BEFORE DELETE ON idea BEGIN SELECT RAISE(ABORT, 'busy'); END")?;
    assert!(matches!(store.delete_idea(&target(&latest)), Err(StoreError::Sql(_))));
    assert_eq!(store.idea(&item.idea_id)?, Some(latest.clone()));
    assert!(store.idea_photo_data(&input.photo_id)?.is_some());
    assert_eq!(store.save_idea(&item, 27)?, latest);
    sql.execute_batch("DROP TRIGGER refuse")?;
    store.delete_idea(&target(&latest))?;
    assert!(store.idea(&item.idea_id)?.is_none());
    Ok(())
}

#[test]
fn e3924_build_and_delete_exclude_each_other_and_retain_ask_history() -> Test {
    let store = Store::open_in_memory(1)?;
    let item = store.save_idea(&idea(), 20)?;
    let mut ask = Ask {
        ask_id: new_id(),
        door: "idea".into(),
        source_id: item.idea_id.clone(),
        source_title: item.title.clone(),
        state: "starting".into(),
        ..Default::default()
    };
    assert!(store.insert_ask(&ask, "")?);
    assert!(matches!(store.delete_idea(&target(&item)), Err(StoreError::Refused(_))));
    assert_eq!(store.idea(&item.idea_id)?, Some(item.clone()));
    ask.state = "started".into();
    store.update_ask(&ask)?;
    store.delete_idea(&target(&item))?;
    assert_eq!(store.ask(&ask.ask_id)?, Some(ask.clone()));
    ask.state = "starting".into();
    assert!(!store.insert_ask(&ask, "")?);
    ask.ask_id = new_id();
    assert!(matches!(store.insert_ask(&ask, ""), Err(StoreError::Refused(_))));
    assert!(store.ask(&ask.ask_id)?.is_none());
    Ok(())
}
