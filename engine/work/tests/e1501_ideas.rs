//! Card E1501: the commands of part 15 through a real engine
//! (CONTRACTS-15.md section 3): `save_idea` with an edit, a link and
//! photos, `put_idea_photo`, `read_idea_photo`, and `list_ideas` and
//! `read_idea` that carry the photos with no bytes.

mod common;
mod support;

use std::time::{SystemTime, UNIX_EPOCH};

use bastion_core::limits::{IDEA_PHOTO_UNPLACED_MS, IDEA_PHOTOS_MAX};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use support::{P4World, app, cli, local_app};

/// A JPEG of `size` bytes for the engine, which checks only the first
/// three: the rest is a byte of the size, so two sizes differ.
fn jpeg(size: usize) -> Vec<u8> {
    let mut data = vec![0xFF, 0xD8, 0xFF, 0xE0];
    data.resize(size, (size % 251) as u8);
    data
}

fn put_of(photo_id: &str, idea_id: &str, size: usize) -> pb::PutIdeaPhoto {
    pb::PutIdeaPhoto {
        photo_id: photo_id.to_string(),
        idea_id: idea_id.to_string(),
        media_type: "image/jpeg".into(),
        width: 1_920,
        height: 1_080,
        data: jpeg(size),
    }
}

fn put(photo_id: &str, idea_id: &str, size: usize) -> Body {
    Body::PutIdeaPhoto(put_of(photo_id, idea_id, size))
}

fn save(idea_id: &str, edited_ms: i64, url: &str, photo_ids: &[&str]) -> pb::SaveIdea {
    pb::SaveIdea {
        idea_id: idea_id.to_string(),
        title: "A walk app".into(),
        body: "The points.".into(),
        summary: String::new(),
        transcript: String::new(),
        source: "typed".into(),
        created_ms: 1_000,
        edited_ms,
        url: url.to_string(),
        photo_ids: photo_ids.iter().map(|id| id.to_string()).collect(),
    }
}

fn read_photo(photo_id: &str) -> Body {
    Body::ReadIdeaPhoto(pb::ReadIdeaPhoto {
        photo_id: photo_id.to_string(),
    })
}

fn idea_of(outcome: Result<Outcome, pb::Error>) -> pb::Idea {
    match outcome {
        Ok(Outcome::Idea(idea)) => idea,
        other => panic!("an idea: {other:?}"),
    }
}

fn photo_of(outcome: Result<Outcome, pb::Error>) -> pb::IdeaPhoto {
    match outcome {
        Ok(Outcome::IdeaPhoto(photo)) => photo,
        other => panic!("a photo: {other:?}"),
    }
}

fn ids(idea: &pb::Idea) -> Vec<&str> {
    idea.photos.iter().map(|photo| photo.photo_id.as_str()).collect()
}

/// The bytes of a stored photo, read through the engine.
async fn bytes_of(w: &P4World, photo_id: &str) -> Option<Vec<u8>> {
    match w.run(read_photo(photo_id)).await {
        Ok(Outcome::IdeaPhotoData(data)) => {
            assert_eq!((data.photo_id.as_str(), data.media_type.as_str()), (photo_id, "image/jpeg"));
            Some(data.data)
        }
        Err(error) if error.code == ErrorCode::NotFound as i32 => None,
        other => panic!("the bytes of a photo: {other:?}"),
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or(0)
}

#[tokio::test(flavor = "multi_thread")]
async fn e1501_a_new_idea_with_photos_and_a_link_is_saved_with_them() {
    let w = P4World::new().await;
    let phone = app();
    let (idea_id, a, b) = (new_id(), new_id(), new_id());
    let sent = photo_of(w.exec(&phone, put(&a, &idea_id, 5_000)).await);
    assert_eq!(
        sent,
        pb::IdeaPhoto {
            photo_id: a.clone(),
            media_type: "image/jpeg".into(),
            width: 1_920,
            height: 1_080,
            bytes: 5_000,
        }
    );
    photo_of(w.exec(&phone, put(&b, &idea_id, 7_000)).await);

    let mut shared = save(&idea_id, 0, "https://x.com/owner/status/1", &[&b, &a]);
    shared.source = "shared".into();
    let saved = idea_of(w.exec(&phone, Body::SaveIdea(shared)).await);
    assert_eq!(
        (saved.source.as_str(), saved.url.as_str(), saved.edited_ms, saved.device_id.as_str()),
        ("shared", "https://x.com/owner/status/1", 0, phone.device_id.as_str())
    );
    assert_eq!(ids(&saved), [b.as_str(), a.as_str()]);
    assert_eq!(saved.photos.iter().map(|photo| photo.bytes).collect::<Vec<_>>(), [7_000, 5_000]);
    assert_eq!(bytes_of(&w, &a).await, Some(jpeg(5_000)));
    assert_eq!(bytes_of(&w, &b).await, Some(jpeg(7_000)));
}

/// An edit changes the title, the body, the link and the photos (one
/// removed, one added, the order changed); the rest stays, and the photo
/// left out is gone.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_an_edit_changes_the_title_body_link_and_photos() {
    let w = P4World::new().await;
    let phone = app();
    let (idea_id, a, b, c, d) = (new_id(), new_id(), new_id(), new_id(), new_id());
    for photo in [&a, &b, &c] {
        photo_of(w.exec(&phone, put(photo, &idea_id, 100)).await);
    }
    let mut first = save(&idea_id, 0, "", &[&a, &b, &c]);
    first.summary = "In short.".into();
    first.transcript = "Owner: a walk app".into();
    let saved = idea_of(w.exec(&phone, Body::SaveIdea(first)).await);

    // The edit, from another device of the owner.
    let mac = app();
    photo_of(w.exec(&mac, put(&d, &idea_id, 300)).await);
    let mut edit = save(&idea_id, 1_795_400_000_000, "https://example.com/walk", &[&d, &c, &a]);
    edit.title = "  A walking app ".into();
    edit.body = "Better points.".into();
    edit.summary = "Not kept".into();
    edit.transcript = "Owner: not kept".into();
    edit.created_ms = 5;
    let edited = idea_of(w.exec(&mac, Body::SaveIdea(edit)).await);
    assert_eq!(
        (edited.title.as_str(), edited.body.as_str(), edited.url.as_str(), edited.edited_ms),
        ("A walking app", "Better points.", "https://example.com/walk", 1_795_400_000_000)
    );
    assert_eq!(ids(&edited), [d.as_str(), c.as_str(), a.as_str()]);
    assert_eq!(
        (
            edited.summary.as_str(),
            edited.transcript.as_str(),
            edited.source.as_str(),
            edited.created_ms,
            edited.device_id.as_str()
        ),
        (
            saved.summary.as_str(),
            saved.transcript.as_str(),
            "typed",
            1_000,
            phone.device_id.as_str()
        )
    );
    assert_eq!(bytes_of(&w, &b).await, None, "the photo left out is gone");
    assert_eq!(bytes_of(&w, &d).await, Some(jpeg(300)));
    assert_eq!(idea_of(w.run(Body::ReadIdea(pb::ReadIdea { idea_id })).await), edited);
}

/// An older edit, an equal one and a retry change nothing: the answer is
/// the idea as stored.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_an_older_edit_and_a_retry_change_nothing() {
    let w = P4World::new().await;
    let phone = app();
    let (idea_id, a, b) = (new_id(), new_id(), new_id());
    photo_of(w.exec(&phone, put(&a, &idea_id, 100)).await);
    photo_of(w.exec(&phone, put(&b, &idea_id, 100)).await);
    let stored = idea_of(
        w.exec(&phone, Body::SaveIdea(save(&idea_id, 20, "https://a.example", &[&a, &b])))
            .await,
    );

    // A retry after a lost answer.
    let retry = save(&idea_id, 20, "https://a.example", &[&a, &b]);
    assert_eq!(idea_of(w.exec(&phone, Body::SaveIdea(retry)).await), stored);
    // The same time with other values, then an older edit that came late.
    for edited_ms in [20, 19, 0] {
        let mut late = save(&idea_id, edited_ms, "", &[&b]);
        late.title = "Late".into();
        assert_eq!(idea_of(w.exec(&app(), Body::SaveIdea(late)).await), stored, "{edited_ms}");
    }
    assert!(bytes_of(&w, &a).await.is_some(), "no photo was removed");
}

/// A newer edit deletes a photo; an older edit that still lists it comes
/// late: the answer is the stored idea, not `FAILED_PRECONDITION`, since a
/// stored `edited_ms` not below the one sent answers before the photos are
/// looked at (CONTRACTS-15.md section 3).
#[tokio::test(flavor = "multi_thread")]
async fn e1501_a_late_older_edit_listing_a_deleted_photo_gets_the_stored_idea() {
    let w = P4World::new().await;
    let phone = app();
    let (idea_id, a, b) = (new_id(), new_id(), new_id());
    photo_of(w.exec(&phone, put(&a, &idea_id, 100)).await);
    photo_of(w.exec(&phone, put(&b, &idea_id, 100)).await);
    idea_of(w.exec(&phone, Body::SaveIdea(save(&idea_id, 0, "", &[&a, &b]))).await);
    let newer = idea_of(w.exec(&phone, Body::SaveIdea(save(&idea_id, 300, "", &[&a]))).await);
    assert_eq!(bytes_of(&w, &b).await, None, "the newer edit deleted b");

    let mut late = save(&idea_id, 200, "https://late.example", &[&a, &b]);
    late.title = "Late".into();
    assert_eq!(idea_of(w.exec(&app(), Body::SaveIdea(late)).await), newer);
    // The same with the newer edit's own time: a retry.
    let again = save(&idea_id, 300, "", &[&b]);
    assert_eq!(idea_of(w.exec(&phone, Body::SaveIdea(again)).await), newer);
}

/// A listed photo that was not sent: `FAILED_PRECONDITION` with its ID,
/// and nothing changes. Sent, the same save passes.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_a_photo_not_sent_is_refused_and_nothing_changes() {
    let w = P4World::new().await;
    let phone = app();
    let (idea_id, a, missing) = (new_id(), new_id(), new_id());
    photo_of(w.exec(&phone, put(&a, &idea_id, 100)).await);

    let refused = w.refused(&phone, Body::SaveIdea(save(&idea_id, 0, "", &[&a, &missing]))).await;
    assert_eq!(
        (refused.code, refused.message),
        (
            ErrorCode::FailedPrecondition as i32,
            format!("Photo {missing} is not on this host. Send it first.")
        )
    );
    let gone = w.refused(&phone, Body::ReadIdea(pb::ReadIdea { idea_id: idea_id.clone() })).await;
    assert_eq!(gone.code, ErrorCode::NotFound as i32, "the idea was not stored");

    // A photo of another idea is not on this idea.
    let (other_idea, other_photo) = (new_id(), new_id());
    photo_of(w.exec(&phone, put(&other_photo, &other_idea, 100)).await);
    let refused = w.refused(&phone, Body::SaveIdea(save(&idea_id, 0, "", &[&other_photo]))).await;
    assert_eq!(refused.code, ErrorCode::FailedPrecondition as i32);

    photo_of(w.exec(&phone, put(&missing, &idea_id, 100)).await);
    let saved = idea_of(w.exec(&phone, Body::SaveIdea(save(&idea_id, 0, "", &[&a, &missing]))).await);
    assert_eq!(ids(&saved), [a.as_str(), missing.as_str()]);
}

/// A stored `photo_id` of the same idea is a retry: the stored photo. Of
/// another idea: `INVALID_ARGUMENT`.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_a_photo_sent_again_is_a_retry_and_another_idea_is_refused() {
    let w = P4World::new().await;
    let (idea_id, photo) = (new_id(), new_id());
    let first = photo_of(w.run(put(&photo, &idea_id, 100)).await);
    let mut again = put_of(&photo, &idea_id, 200);
    again.width = 10;
    assert_eq!(photo_of(w.run(Body::PutIdeaPhoto(again)).await), first);
    assert_eq!(bytes_of(&w, &photo).await, Some(jpeg(100)));

    let refused = w.refused(&app(), put(&photo, &new_id(), 100)).await;
    assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    assert!(refused.message.starts_with("photo_id"), "{}", refused.message);
}

/// `2 × IDEA_PHOTOS_MAX` photos of an idea, placed or not: the next one is
/// `LIMIT_EXCEEDED`.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_too_many_photos_waiting_is_refused() {
    let w = P4World::new().await;
    let phone = app();
    let idea_id = new_id();
    let placed: Vec<String> = (0..IDEA_PHOTOS_MAX).map(|_| new_id()).collect();
    for photo in &placed {
        photo_of(w.exec(&phone, put(photo, &idea_id, 10)).await);
    }
    let listed: Vec<&str> = placed.iter().map(String::as_str).collect();
    idea_of(w.exec(&phone, Body::SaveIdea(save(&idea_id, 0, "", &listed))).await);
    for _ in 0..IDEA_PHOTOS_MAX {
        photo_of(w.exec(&phone, put(&new_id(), &idea_id, 10)).await);
    }
    let refused = w.refused(&phone, put(&new_id(), &idea_id, 10)).await;
    assert_eq!(
        (refused.code, refused.message.as_str()),
        (ErrorCode::LimitExceeded as i32, "This idea has too many photos waiting.")
    );
    // A retry of a photo that is there still answers.
    photo_of(w.exec(&phone, put(&placed[0], &idea_id, 10)).await);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1501_an_unknown_photo_is_not_found() {
    let w = P4World::new().await;
    let refused = w.refused(&app(), read_photo(&new_id())).await;
    assert_eq!(refused.code, ErrorCode::NotFound as i32);
}

/// A photo that breaks a rule of `put_idea_photo` or a save that breaks a
/// rule of `save_idea` is `INVALID_ARGUMENT` through the engine, and
/// nothing is stored. (Each rule has its test in `ideas.rs`.)
#[tokio::test(flavor = "multi_thread")]
async fn e1501_a_bad_photo_or_save_is_refused_and_stores_nothing() {
    let w = P4World::new().await;
    let (idea_id, photo) = (new_id(), new_id());
    let mut png = put_of(&photo, &idea_id, 100);
    png.media_type = "image/png".into();
    let refused = w.refused(&app(), Body::PutIdeaPhoto(png)).await;
    assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    assert_eq!(bytes_of(&w, &photo).await, None);

    let refused = w
        .refused(&app(), Body::SaveIdea(save(&idea_id, 0, "javascript:alert(1)", &[])))
        .await;
    assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    let refused = w.refused(&app(), Body::SaveIdea(save(&idea_id, 0, "", &[&photo, &photo]))).await;
    assert_eq!(refused.code, ErrorCode::InvalidArgument as i32);
    assert!(w.stored(|s| s.list_ideas()).is_empty());
}

/// The cleanup of CONTRACTS-15.md 2.2 runs in `put_idea_photo`, with the
/// engine's clock: a photo stored by the test at a time of its choice
/// (the fake clock) with no place, older than `IDEA_PHOTO_UNPLACED_MS`,
/// goes at the next put; a placed one and a younger one stay. A save, a
/// list and a read clean nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_the_unplaced_cleanup_runs_in_put_idea_photo() {
    let w = P4World::new().await;
    let (idea_id, old, placed, young) = (new_id(), new_id(), new_id(), new_id());
    let long_ago = now_ms() - IDEA_PHOTO_UNPLACED_MS - 60_000;
    let lately = now_ms() - IDEA_PHOTO_UNPLACED_MS + 3_600_000;
    w.stored(|s| s.put_idea_photo(&put_of(&old, &new_id(), 10), "phone", long_ago));
    w.stored(|s| s.put_idea_photo(&put_of(&placed, &idea_id, 10), "phone", long_ago));
    w.stored(|s| s.put_idea_photo(&put_of(&young, &new_id(), 10), "phone", lately));
    idea_of(w.run(Body::SaveIdea(save(&idea_id, 0, "", &[&placed]))).await);
    idea_of(w.run(Body::ReadIdea(pb::ReadIdea { idea_id: idea_id.clone() })).await);
    assert!(matches!(w.run(Body::ListIdeas(pb::ListIdeas {})).await, Ok(Outcome::Ideas(_))));
    assert!(bytes_of(&w, &old).await.is_some(), "only a put cleans");

    photo_of(w.run(put(&new_id(), &new_id(), 10)).await);
    assert_eq!(bytes_of(&w, &old).await, None, "older than the limit, with no place");
    assert!(bytes_of(&w, &placed).await.is_some(), "a placed photo stays");
    assert!(bytes_of(&w, &young).await.is_some(), "a younger one stays");
}

/// `list_ideas` and `read_idea` carry `edited_ms`, `url` and the photos in
/// their order with their size: never the bytes.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_the_list_and_the_read_carry_photos_with_no_bytes() {
    let w = P4World::new().await;
    let (idea_id, a, b) = (new_id(), new_id(), new_id());
    photo_of(w.run(put(&a, &idea_id, 300_000)).await);
    photo_of(w.run(put(&b, &idea_id, 200_000)).await);
    let saved = idea_of(w.run(Body::SaveIdea(save(&idea_id, 0, "https://example.com/a", &[&b, &a]))).await);
    let edited = idea_of(w.run(Body::SaveIdea(save(&idea_id, 9, "https://example.com/b", &[&b, &a]))).await);
    assert_ne!(saved, edited);
    let list = match w.run(Body::ListIdeas(pb::ListIdeas {})).await {
        Ok(Outcome::Ideas(list)) => list,
        other => panic!("ideas: {other:?}"),
    };
    use prost::Message;
    assert!(list.encoded_len() < 1_000, "no bytes in the list: {}", list.encoded_len());
    assert_eq!(list.ideas.len(), 1);
    assert_eq!(list.ideas[0], edited);
    let listed = &list.ideas[0];
    assert_eq!((listed.edited_ms, listed.url.as_str()), (9, "https://example.com/b"));
    assert_eq!(ids(listed), [b.as_str(), a.as_str()]);
    assert_eq!(
        listed.photos.iter().map(|photo| photo.bytes).collect::<Vec<_>>(),
        [200_000, 300_000]
    );
    let read = idea_of(w.run(Body::ReadIdea(pb::ReadIdea { idea_id })).await);
    assert_eq!(read, edited);
    assert!(read.encoded_len() < 1_000, "no bytes in the read");
}

/// An agent on the host speaks as `cli`: it neither sends nor reads a
/// photo of the owner (CONTRACTS-10.md 2.2, the rule of part 15). The app
/// on the local socket is no `cli`.
#[tokio::test(flavor = "multi_thread")]
async fn e1501_the_tool_on_the_host_is_refused_the_two_new_commands() {
    let w = P4World::new().await;
    let (idea_id, photo) = (new_id(), new_id());
    photo_of(w.run(put(&photo, &idea_id, 100)).await);
    for body in [put(&new_id(), &idea_id, 100), read_photo(&photo)] {
        let refused = w.refused(&cli(), body.clone()).await;
        assert_eq!(
            (refused.code, refused.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, "Use the app."),
            "{body:?}"
        );
    }
    assert!(matches!(
        w.exec(&local_app(), read_photo(&photo)).await,
        Ok(Outcome::IdeaPhotoData(data)) if data.data.len() == 100
    ));
}

/// The two new commands are of protocol 2 only.
#[test]
fn e1501_the_two_new_commands_need_protocol_2() {
    for body in [
        Body::PutIdeaPhoto(pb::PutIdeaPhoto::default()),
        Body::ReadIdeaPhoto(pb::ReadIdeaPhoto::default()),
    ] {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        let error = bastion_net::version::check_command(1, &command).expect_err("version 1");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument, "This command needs protocol 2.")
        );
        assert!(bastion_net::version::check_command(2, &command).is_ok());
    }
}
