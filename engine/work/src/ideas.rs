//! Card E1001. The commands of the ideas and of the feedback
//! (CONTRACTS-10.md 2.2), and the engine side of the hub tool
//! `send_feedback` (section 3). The tables are `pitwall_store::ideas` and
//! `pitwall_store::feedback`.
//!
//! Each is one short store call: none is stored as a command result, and
//! none looks at the state of a workspace.

use pitwall_agent::hub::{self, CallOutcome, FEEDBACK_SAVED, FEEDBACK_TOO_MUCH};
use pitwall_core::EngineError;
use pitwall_core::limits::{IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES, IDEA_TRANSCRIPT_MAX_BYTES};
use pitwall_protocol::ids::{is_lower_uuid, new_id};
use pitwall_protocol::pb;
use pitwall_term::registry::Caller;
use serde_json::Value;

use crate::engine::{Engine, now_ms};

impl Engine {
    /// `save_idea` (2.2): the checks, then the idea with the trimmed title,
    /// the caller's device and the engine's clock. An `idea_id` that is
    /// stored already changes nothing and answers the stored idea.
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
        let _ = (put, caller);
        pitwall_protocol::not_built("E1501")
    }

    /// `read_idea_photo` (CONTRACTS-15.md section 3): the bytes of one stored
    /// photo, placed or not. `NOT_FOUND` for an unknown ID.
    pub(crate) fn read_idea_photo(&self, photo_id: &str) -> Result<pb::IdeaPhotoData, EngineError> {
        let _ = photo_id;
        pitwall_protocol::not_built("E1501")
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
/// `INVALID_ARGUMENT` of the first rule of 2.2 that it breaks. No error text
/// holds a field of the idea.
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
    if save.source != "voice" && save.source != "typed" {
        return Err(EngineError::invalid("source must be voice or typed"));
    }
    if save.created_ms <= 0 {
        return Err(EngineError::invalid("created_ms must be above 0"));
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
        // Part 15 (CONTRACTS-15.md section 3): E1501 checks and keeps them.
        ..Default::default()
    })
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
}
