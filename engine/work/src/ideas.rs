//! Card E1001. The commands of the ideas and of the feedback
//! (CONTRACTS-10.md 2.2), and the engine side of the hub tool
//! `send_feedback` (section 3). The tables are `bastion_store::ideas` and
//! `bastion_store::feedback`.
//!
//! Each is one short store call: none is stored as a command result, and
//! none looks at the state of a workspace.
//!
//! Card E1501 (CONTRACTS-15.md section 3): `save_idea` takes an edit, a link
//! and the IDs of its photos; `put_idea_photo` and `read_idea_photo` carry
//! the photos.

use bastion_agent::hub::{self, CallOutcome, FEEDBACK_SAVED, FEEDBACK_TOO_MUCH};
use bastion_core::EngineError;
use bastion_core::limits::{
    IDEA_PHOTO_MAX_BYTES, IDEA_PHOTO_MAX_EDGE, IDEA_PHOTOS_MAX, IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES, IDEA_TRANSCRIPT_MAX_BYTES,
    IDEA_URL_MAX_BYTES,
};
use bastion_protocol::ids::{is_lower_uuid, new_id};
use bastion_protocol::pb;
use bastion_term::registry::Caller;
use serde_json::Value;

use crate::engine::{Engine, now_ms};

impl Engine {
    /// `save_idea` (2.2): the checks, then the idea with the trimmed title,
    /// the caller's device and the engine's clock. An `idea_id` that is
    /// stored already changes nothing and answers the stored idea, unless
    /// the save is a newer edit (CONTRACTS-15.md 2.2). A listed photo that is
    /// not stored with this idea: `FAILED_PRECONDITION`, and nothing changes.
    pub(crate) fn save_idea(&self, save: pb::SaveIdea, caller: &Caller) -> Result<pb::Idea, EngineError> {
        let idea = checked_idea(save, &caller.device_id)?;
        self.store(|s| s.save_idea(&idea, now_ms()))
    }

    /// `list_ideas` (2.2): newest first, with no transcript, within
    /// `IDEA_LIST_MAX` and `IDEA_LIST_BYTES`.
    pub(crate) fn list_ideas(&self) -> Result<pb::IdeaList, EngineError> {
        Ok(pb::IdeaList {
            ideas: self.store(|s| s.list_ideas())?,
        })
    }

    /// `put_idea_photo` (CONTRACTS-15.md section 3): the checks, then the
    /// photo with the caller's device and the engine's clock, and the
    /// cleanup of unplaced photos (2.2). A stored `photo_id` of the same idea
    /// changes nothing and answers the stored photo.
    pub(crate) fn put_idea_photo(&self, put: pb::PutIdeaPhoto, caller: &Caller) -> Result<pb::IdeaPhoto, EngineError> {
        check_photo(&put)?;
        self.store(|s| s.put_idea_photo(&put, &caller.device_id, now_ms()))
    }

    /// `read_idea_photo` (CONTRACTS-15.md section 3): the bytes of one stored
    /// photo, placed or not. `NOT_FOUND` for an unknown ID.
    pub(crate) fn read_idea_photo(&self, photo_id: &str) -> Result<pb::IdeaPhotoData, EngineError> {
        self.store(|s| s.idea_photo_data(photo_id))?
            .ok_or_else(|| EngineError::not_found(format!("no photo {photo_id}")))
    }

    /// `read_idea` (2.2): the whole idea. `NOT_FOUND` for an unknown ID.
    pub(crate) fn read_idea(&self, idea_id: &str) -> Result<pb::Idea, EngineError> {
        self.store(|s| s.idea(idea_id))?
            .ok_or_else(|| EngineError::not_found(format!("no idea {idea_id}")))
    }

    /// `list_feedback` (2.2): newest first, at most `FEEDBACK_LIST_MAX`.
    pub(crate) fn list_feedback(&self) -> Result<pb::FeedbackList, EngineError> {
        Ok(pb::FeedbackList {
            feedback: self.store(|s| s.list_feedback())?,
        })
    }

    /// `update_feedback` (2.2): any state to any state. `INVALID_ARGUMENT`
    /// for `UNSPECIFIED` (or a number that the schema does not know),
    /// `NOT_FOUND` for an unknown ID.
    pub(crate) fn update_feedback(&self, update: pb::UpdateFeedback) -> Result<pb::Feedback, EngineError> {
        let state = match pb::FeedbackState::try_from(update.state) {
            Ok(pb::FeedbackState::Unspecified) | Err(_) => {
                return Err(EngineError::invalid("state must be NEW, ACCEPTED or DROPPED"));
            }
            Ok(state) => state,
        };
        self.store(|s| s.update_feedback(&update.feedback_id, state))
    }

    /// One call of the hub tool `send_feedback` by the agent of `chat`
    /// (section 3): the arguments are checked (a bad one is a tool error with
    /// its reason), then the feedback is stored in state `NEW` with the
    /// chat's IDs, agent and model, unless the chat sent `FEEDBACK_PER_HOUR`
    /// in the last 60 minutes. A store that fails is a tool error, and the
    /// log has its cause.
    pub(crate) fn send_feedback(&self, chat: &pb::Chat, arguments: &Value) -> CallOutcome {
        let text = |text: &str, is_error: bool| CallOutcome::Text {
            text: text.to_string(),
            is_error,
        };
        let asked = match hub::feedback_arguments(arguments) {
            Ok(asked) => asked,
            Err(reason) => return text(&reason, true),
        };
        let project_id = if chat.workspace_id.is_empty() {
            Ok(String::new())
        } else {
            self.workspace(&chat.workspace_id).map(|workspace| workspace.project_id)
        };
        let feedback = project_id.and_then(|project_id| {
            let created_ms = i64::try_from(now_ms()).map_err(|error| EngineError::internal("the clock", error))?;
            Ok(pb::Feedback {
                feedback_id: new_id(),
                kind: asked.kind as i32,
                title: asked.title,
                details: asked.details,
                state: pb::FeedbackState::New as i32,
                chat_id: chat.chat_id.clone(),
                workspace_id: chat.workspace_id.clone(),
                project_id,
                agent: chat.agent.clone(),
                model: chat.model.clone(),
                created_ms,
            })
        });
        match feedback.and_then(|feedback| self.store(|s| s.add_feedback(&feedback))) {
            Ok(true) => text(FEEDBACK_SAVED, false),
            Ok(false) => text(FEEDBACK_TOO_MUCH, true),
            Err(error) => {
                tracing::error!(%error, chat_id = %chat.chat_id, "a feedback could not be stored");
                text(&format!("The feedback was not saved: {}", error.message), true)
            }
        }
    }
}

/// The idea of a `save_idea` from the device `device_id`, or the
/// `INVALID_ARGUMENT` of the first rule of CONTRACTS-10.md 2.2 and
/// CONTRACTS-15.md section 3 that it breaks. The photos are its
/// `photo_ids`, in their order, with no size: the store knows them. No error
/// text holds a field of the idea.
fn checked_idea(save: pb::SaveIdea, device_id: &str) -> Result<pb::Idea, EngineError> {
    if !is_lower_uuid(&save.idea_id) {
        return Err(EngineError::invalid("idea_id must be a UUID in lower case"));
    }
    let title = save.title.trim();
    if title.is_empty() || title.len() > IDEA_TITLE_MAX_BYTES {
        return Err(EngineError::invalid(format!("title must be 1 to {IDEA_TITLE_MAX_BYTES} bytes")));
    }
    if save.body.len() > IDEA_TEXT_MAX_BYTES {
        return Err(EngineError::invalid(format!("body must be at most {IDEA_TEXT_MAX_BYTES} bytes")));
    }
    if save.summary.len() > IDEA_TEXT_MAX_BYTES {
        return Err(EngineError::invalid(format!("summary must be at most {IDEA_TEXT_MAX_BYTES} bytes")));
    }
    if save.transcript.len() > IDEA_TRANSCRIPT_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "transcript must be at most {IDEA_TRANSCRIPT_MAX_BYTES} bytes"
        )));
    }
    if !["voice", "typed", "shared"].contains(&save.source.as_str()) {
        return Err(EngineError::invalid("source must be voice, typed or shared"));
    }
    if save.created_ms <= 0 {
        return Err(EngineError::invalid("created_ms must be above 0"));
    }
    if save.edited_ms < 0 {
        return Err(EngineError::invalid("edited_ms must be 0 or above"));
    }
    if !is_link(&save.url) {
        return Err(EngineError::invalid(format!(
            "url must be empty, or http:// or https:// and a link with no space, at most {IDEA_URL_MAX_BYTES} bytes"
        )));
    }
    if save.photo_ids.len() > IDEA_PHOTOS_MAX {
        return Err(EngineError::invalid(format!(
            "photo_ids must hold at most {IDEA_PHOTOS_MAX} photos"
        )));
    }
    if !save.photo_ids.iter().all(|id| is_lower_uuid(id)) {
        return Err(EngineError::invalid("photo_ids must be UUIDs in lower case"));
    }
    if save.photo_ids.iter().enumerate().any(|(n, id)| save.photo_ids[..n].contains(id)) {
        return Err(EngineError::invalid("photo_ids must not hold a photo twice"));
    }
    Ok(pb::Idea {
        title: title.to_string(),
        idea_id: save.idea_id,
        body: save.body,
        summary: save.summary,
        transcript: save.transcript,
        source: save.source,
        created_ms: save.created_ms,
        device_id: device_id.to_string(),
        talk_id: String::new(),
        edited_ms: save.edited_ms,
        url: save.url,
        photos: save
            .photo_ids
            .into_iter()
            .map(|photo_id| pb::IdeaPhoto {
                photo_id,
                ..Default::default()
            })
            .collect(),
    })
}

/// The rule of `url` (CONTRACTS-15.md section 3): empty, or `http://` or
/// `https://` then at least one character, with no space and no control
/// character, at most `IDEA_URL_MAX_BYTES`.
fn is_link(url: &str) -> bool {
    if url.is_empty() {
        return true;
    }
    let rest = url.strip_prefix("https://").or_else(|| url.strip_prefix("http://"));
    url.len() <= IDEA_URL_MAX_BYTES
        && rest.is_some_and(|rest| !rest.is_empty())
        && !url.chars().any(|c| c.is_whitespace() || c.is_control())
}

/// The `INVALID_ARGUMENT` of the first rule of `put_idea_photo`
/// (CONTRACTS-15.md section 3) that `put` breaks, if any.
fn check_photo(put: &pb::PutIdeaPhoto) -> Result<(), EngineError> {
    if !is_lower_uuid(&put.photo_id) {
        return Err(EngineError::invalid("photo_id must be a UUID in lower case"));
    }
    if !is_lower_uuid(&put.idea_id) {
        return Err(EngineError::invalid("idea_id must be a UUID in lower case"));
    }
    if put.media_type != "image/jpeg" {
        return Err(EngineError::invalid("media_type must be image/jpeg"));
    }
    if put.data.is_empty() || put.data.len() > IDEA_PHOTO_MAX_BYTES {
        return Err(EngineError::invalid(format!("data must be 1 to {IDEA_PHOTO_MAX_BYTES} bytes")));
    }
    if !put.data.starts_with(&[0xFF, 0xD8, 0xFF]) {
        return Err(EngineError::invalid("data must be a JPEG: it starts with FF D8 FF"));
    }
    if !(1..=IDEA_PHOTO_MAX_EDGE).contains(&put.width) {
        return Err(EngineError::invalid(format!("width must be 1 to {IDEA_PHOTO_MAX_EDGE} pixels")));
    }
    if !(1..=IDEA_PHOTO_MAX_EDGE).contains(&put.height) {
        return Err(EngineError::invalid(format!("height must be 1 to {IDEA_PHOTO_MAX_EDGE} pixels")));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn save() -> pb::SaveIdea {
        pb::SaveIdea {
            idea_id: "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b01".into(),
            title: "  A walk app  \n".into(),
            body: "Points.".into(),
            summary: String::new(),
            transcript: String::new(),
            source: "typed".into(),
            created_ms: 5,
            ..Default::default()
        }
    }

    #[test]
    fn e1001_a_good_idea_gets_the_trimmed_title_and_the_device() {
        let idea = checked_idea(save(), "phone-1").expect("good");
        assert_eq!(idea.title, "A walk app");
        assert_eq!(idea.device_id, "phone-1");
        assert_eq!(idea.idea_id, save().idea_id);
    }

    #[test]
    fn e1001_each_rule_of_save_idea_refuses() {
        type Change = Box<dyn Fn(&mut pb::SaveIdea)>;
        let cases: Vec<(Change, &str)> = vec![
            (Box::new(|s| s.idea_id = "0B6C3A52-9D4E-4F1A-8C2B-7E5D6F8A9B01".into()), "idea_id"),
            (Box::new(|s| s.idea_id = "not-a-uuid".into()), "idea_id"),
            (Box::new(|s| s.title = " \n ".into()), "title"),
            (Box::new(|s| s.title = "t".repeat(IDEA_TITLE_MAX_BYTES + 1)), "title"),
            (Box::new(|s| s.body = "b".repeat(IDEA_TEXT_MAX_BYTES + 1)), "body"),
            (Box::new(|s| s.summary = "s".repeat(IDEA_TEXT_MAX_BYTES + 1)), "summary"),
            (Box::new(|s| s.transcript = "t".repeat(IDEA_TRANSCRIPT_MAX_BYTES + 1)), "transcript"),
            (Box::new(|s| s.source = "spoken".into()), "source"),
            (Box::new(|s| s.created_ms = 0), "created_ms"),
        ];
        for (change, field) in cases {
            let mut asked = save();
            change(&mut asked);
            let error = checked_idea(asked, "phone-1").expect_err(field);
            assert_eq!(error.code, pb::ErrorCode::InvalidArgument, "{field}");
            assert!(error.message.starts_with(field), "{field}: {}", error.message);
        }
        // At the limits, each passes.
        let mut full = save();
        full.title = "t".repeat(IDEA_TITLE_MAX_BYTES);
        full.body = "b".repeat(IDEA_TEXT_MAX_BYTES);
        full.summary = "s".repeat(IDEA_TEXT_MAX_BYTES);
        full.transcript = "t".repeat(IDEA_TRANSCRIPT_MAX_BYTES);
        full.source = "voice".into();
        assert!(checked_idea(full, "phone-1").is_ok());
    }

    // Part 15 (CONTRACTS-15.md section 3): the rules of `save_idea` and of
    // `put_idea_photo`, one test each.

    const PHOTO: &str = "0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9b11";

    fn photo_ids(count: usize) -> Vec<String> {
        (0..count).map(|n| format!("0b6c3a52-9d4e-4f1a-8c2b-7e5d6f8a9c{n:02}")).collect()
    }

    /// The message of the `INVALID_ARGUMENT` of a save, which starts with the field.
    fn refused(asked: pb::SaveIdea) -> String {
        let error = checked_idea(asked, "phone-1").expect_err("refused");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
        error.message
    }

    #[test]
    fn e1501_an_edit_with_a_link_and_photos_keeps_them_in_their_order() {
        let mut asked = save();
        asked.source = "shared".into();
        asked.edited_ms = 7;
        asked.url = "https://x.com/owner/status/1?ref=a".into();
        asked.photo_ids = photo_ids(IDEA_PHOTOS_MAX);
        asked.photo_ids.reverse();
        let idea = checked_idea(asked.clone(), "phone-1").expect("good");
        assert_eq!(
            (idea.source.as_str(), idea.edited_ms, idea.url.as_str()),
            ("shared", 7, asked.url.as_str())
        );
        let ids: Vec<String> = idea.photos.iter().map(|photo| photo.photo_id.clone()).collect();
        assert_eq!(ids, asked.photo_ids);
        // No link and no photo is the save of part 10.
        let plain = checked_idea(save(), "phone-1").expect("good");
        assert_eq!((plain.edited_ms, plain.url.as_str(), plain.photos.len()), (0, "", 0));
    }

    #[test]
    fn e1501_save_idea_refuses_another_source() {
        for source in ["", "Shared", "link"] {
            let mut asked = save();
            asked.source = source.into();
            assert_eq!(refused(asked), "source must be voice, typed or shared", "{source:?}");
        }
    }

    #[test]
    fn e1501_save_idea_refuses_an_edited_ms_below_0() {
        let mut asked = save();
        asked.edited_ms = -1;
        assert!(refused(asked).starts_with("edited_ms"));
    }

    #[test]
    fn e1501_save_idea_refuses_a_url_that_is_not_a_link() {
        let long = format!("https://example.com/{}", "a".repeat(IDEA_URL_MAX_BYTES - 20 + 1));
        for url in [
            "ftp://example.com",
            "example.com",
            "http://",
            "https://",
            "https://example.com/a b",
            "https://example.com/\u{7}",
            "https://example.com/\n",
            "https://example.com/\t",
            " https://example.com",
            long.as_str(),
        ] {
            let mut asked = save();
            asked.url = url.into();
            assert!(refused(asked).starts_with("url"), "{url:?}");
        }
        let at_the_limit = format!("https://example.com/{}", "a".repeat(IDEA_URL_MAX_BYTES - 20));
        assert_eq!(at_the_limit.len(), IDEA_URL_MAX_BYTES);
        for url in ["", "http://a", "https://x.com/a?b=c#d", "https://例え.jp/é", at_the_limit.as_str()] {
            let mut asked = save();
            asked.url = url.into();
            assert!(checked_idea(asked, "phone-1").is_ok(), "{url:?}");
        }
    }

    #[test]
    fn e1501_save_idea_refuses_more_photos_than_its_max() {
        let mut asked = save();
        asked.photo_ids = photo_ids(IDEA_PHOTOS_MAX + 1);
        assert!(refused(asked).starts_with("photo_ids"));
    }

    #[test]
    fn e1501_save_idea_refuses_a_photo_id_that_is_not_a_lower_uuid() {
        for bad in [PHOTO.to_uppercase(), "photo-1".to_string(), String::new()] {
            let mut asked = save();
            asked.photo_ids = vec![PHOTO.to_string(), bad.clone()];
            assert_eq!(refused(asked), "photo_ids must be UUIDs in lower case", "{bad:?}");
        }
    }

    #[test]
    fn e1501_save_idea_refuses_a_photo_listed_twice() {
        let mut asked = save();
        asked.photo_ids = photo_ids(3);
        asked.photo_ids.push(asked.photo_ids[1].clone());
        assert_eq!(refused(asked), "photo_ids must not hold a photo twice");
    }

    fn put() -> pb::PutIdeaPhoto {
        let mut data = vec![0xFF, 0xD8, 0xFF, 0xE0];
        data.resize(64, 0);
        pb::PutIdeaPhoto {
            photo_id: PHOTO.into(),
            idea_id: save().idea_id,
            media_type: "image/jpeg".into(),
            width: 640,
            height: 480,
            data,
        }
    }

    /// The field that `check_photo` names for `put`, after one change.
    fn refused_photo(change: impl FnOnce(&mut pb::PutIdeaPhoto)) -> String {
        let mut asked = put();
        change(&mut asked);
        let error = check_photo(&asked).expect_err("refused");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
        error.message
    }

    #[test]
    fn e1501_a_good_photo_passes_at_its_limits() {
        assert!(check_photo(&put()).is_ok());
        let mut full = put();
        full.data.resize(IDEA_PHOTO_MAX_BYTES, 7);
        (full.width, full.height) = (IDEA_PHOTO_MAX_EDGE, IDEA_PHOTO_MAX_EDGE);
        assert!(check_photo(&full).is_ok());
        let mut small = put();
        small.data = vec![0xFF, 0xD8, 0xFF];
        (small.width, small.height) = (1, 1);
        assert!(check_photo(&small).is_ok());
    }

    #[test]
    fn e1501_put_idea_photo_refuses_a_photo_id_that_is_not_a_lower_uuid() {
        assert!(refused_photo(|p| p.photo_id = PHOTO.to_uppercase()).starts_with("photo_id"));
        assert!(refused_photo(|p| p.photo_id = "photo-1".into()).starts_with("photo_id"));
    }

    #[test]
    fn e1501_put_idea_photo_refuses_an_idea_id_that_is_not_a_lower_uuid() {
        assert!(refused_photo(|p| p.idea_id = p.idea_id.to_uppercase()).starts_with("idea_id"));
        assert!(refused_photo(|p| p.idea_id = String::new()).starts_with("idea_id"));
    }

    #[test]
    fn e1501_put_idea_photo_refuses_another_media_type() {
        for media_type in ["image/png", "image/JPEG", ""] {
            assert!(
                refused_photo(|p| p.media_type = media_type.into()).starts_with("media_type"),
                "{media_type:?}"
            );
        }
    }

    #[test]
    fn e1501_put_idea_photo_refuses_no_data_and_too_much() {
        assert!(refused_photo(|p| p.data.clear()).starts_with("data must be 1 to"));
        assert!(refused_photo(|p| p.data.resize(IDEA_PHOTO_MAX_BYTES + 1, 7)).starts_with("data must be 1 to"));
    }

    #[test]
    fn e1501_put_idea_photo_refuses_data_that_is_not_a_jpeg() {
        assert!(refused_photo(|p| p.data[2] = 0xFE).starts_with("data must be a JPEG"));
        assert!(refused_photo(|p| p.data = b"\x89PNG\r\n\x1a\n".to_vec()).starts_with("data must be a JPEG"));
        assert!(refused_photo(|p| p.data = vec![0xFF, 0xD8]).starts_with("data must be a JPEG"));
    }

    #[test]
    fn e1501_put_idea_photo_refuses_a_width_out_of_its_range() {
        assert!(refused_photo(|p| p.width = 0).starts_with("width"));
        assert!(refused_photo(|p| p.width = IDEA_PHOTO_MAX_EDGE + 1).starts_with("width"));
    }

    #[test]
    fn e1501_put_idea_photo_refuses_a_height_out_of_its_range() {
        assert!(refused_photo(|p| p.height = 0).starts_with("height"));
        assert!(refused_photo(|p| p.height = IDEA_PHOTO_MAX_EDGE + 1).starts_with("height"));
    }
}
