//! Card E1001: the commands of part 10 and the hub tool `send_feedback`
//! through a real engine (CONTRACTS-10.md sections 2 to 4). No call leaves
//! this Mac: `start_voice` is tried here only with no key; its call to
//! ElevenLabs is tested in `voice.rs` against a server on this Mac.

mod common;
mod support;

use std::os::unix::fs::PermissionsExt;

use bastion_core::limits::FEEDBACK_PER_HOUR;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use serde_json::{Value, json};
use support::{P4World, app, cli, local_app, mcp};

fn save(idea_id: &str, created_ms: i64) -> Body {
    Body::SaveIdea(pb::SaveIdea {
        idea_id: idea_id.to_string(),
        title: format!("  Idea at {created_ms}\n"),
        body: "The points.".into(),
        summary: "In short.".into(),
        transcript: "Owner: a walk app\nAgent: why?".into(),
        source: "voice".into(),
        created_ms,
        // Part 15 added fields to `SaveIdea` (CONTRACTS-15.md): none matters here.
        ..Default::default()
    })
}

fn idea_of(outcome: Result<Outcome, pb::Error>) -> pb::Idea {
    match outcome {
        Ok(Outcome::Idea(idea)) => idea,
        other => panic!("an idea: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1001_ideas_are_saved_once_listed_newest_first_and_read_whole() {
    let w = P4World::new().await;
    let phone = app();
    let first = new_id();
    let saved = idea_of(w.exec(&phone, save(&first, 2_000)).await);
    assert_eq!(saved.title, "Idea at 2000");
    assert_eq!(saved.device_id, phone.device_id);
    assert_eq!(saved.transcript, "Owner: a walk app\nAgent: why?");

    // A retry after a lost answer, from another device even: nothing changes.
    let again = idea_of(w.exec(&app(), save(&first, 9_999)).await);
    assert_eq!(again, saved);

    let (second, third) = (new_id(), new_id());
    idea_of(w.exec(&phone, save(&second, 3_000)).await);
    idea_of(w.exec(&phone, save(&third, 1_000)).await);
    let list = match w.run(Body::ListIdeas(pb::ListIdeas {})).await {
        Ok(Outcome::Ideas(list)) => list,
        other => panic!("ideas: {other:?}"),
    };
    let ids: Vec<&str> = list.ideas.iter().map(|idea| idea.idea_id.as_str()).collect();
    assert_eq!(ids, [second.as_str(), first.as_str(), third.as_str()]);
    assert!(list.ideas.iter().all(|idea| idea.transcript.is_empty()));

    let read = idea_of(w.run(Body::ReadIdea(pb::ReadIdea { idea_id: first.clone() })).await);
    assert_eq!(read, saved);
    let missing = w.refused(&app(), Body::ReadIdea(pb::ReadIdea { idea_id: new_id() })).await;
    assert_eq!(missing.code, ErrorCode::NotFound as i32);

    // A bad idea is refused and not stored.
    let bad = w.refused(&phone, save("NOT-A-UUID", 5)).await;
    assert_eq!(bad.code, ErrorCode::InvalidArgument as i32);
}

/// The hub list of a chat holds `send_feedback` right after
/// `workspace_info`, with the hint that keeps Codex from asking.
#[tokio::test(flavor = "multi_thread")]
async fn e1001_send_feedback_is_in_the_hub_list_of_a_chat() {
    let w = P4World::new().await;
    let workspace = w.workspace("lima").await;
    let chat = w.chat(&workspace.workspace_id).await;
    let reply = w
        .hub(&mcp(), &chat.chat_id, &json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}))
        .await
        .expect("a reply");
    let tools = reply["result"]["tools"].as_array().expect("tools");
    let names: Vec<&str> = tools.iter().filter_map(|tool| tool["name"].as_str()).collect();
    assert_eq!(names[..2], ["workspace_info", "send_feedback"], "{names:?}");
    assert_eq!(tools[1]["annotations"], json!({"readOnlyHint": true}));
    assert_eq!(tools[1]["inputSchema"]["required"], json!(["kind", "title", "details"]));
}

fn call(id: u64, arguments: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/call", "params": {"name": "send_feedback", "arguments": arguments}})
}

fn text_of(reply: &Value) -> (String, bool) {
    (
        reply["result"]["content"][0]["text"].as_str().expect("a text").to_string(),
        reply["result"]["isError"].as_bool().expect("isError"),
    )
}

#[tokio::test(flavor = "multi_thread")]
async fn e1001_feedback_is_stored_with_the_chat_and_limited_by_the_hour() {
    let w = P4World::new().await;
    let workspace = w.workspace("quito").await;
    let chat = w.chat_with_model(&workspace.workspace_id, "sonnet").await;
    let good = json!({"kind": "missing_tool", "title": "  No PDF reader ", "details": "I tried to read the spec."});

    let reply = w.hub(&mcp(), &chat.chat_id, &call(1, good.clone())).await.expect("a reply");
    assert_eq!(
        text_of(&reply),
        ("Feedback saved. The owner reads it on the Feedback page.".to_string(), false)
    );
    let list = match w.run(Body::ListFeedback(pb::ListFeedback {})).await {
        Ok(Outcome::FeedbackList(list)) => list.feedback,
        other => panic!("feedback: {other:?}"),
    };
    assert_eq!(list.len(), 1);
    let feedback = &list[0];
    assert_eq!(feedback.kind(), pb::FeedbackKind::MissingTool);
    assert_eq!(feedback.state(), pb::FeedbackState::New);
    assert_eq!(
        (
            feedback.title.as_str(),
            feedback.details.as_str(),
            feedback.chat_id.as_str(),
            feedback.workspace_id.as_str(),
            feedback.project_id.as_str(),
            feedback.agent.as_str(),
            feedback.model.as_str()
        ),
        (
            "No PDF reader",
            "I tried to read the spec.",
            chat.chat_id.as_str(),
            workspace.workspace_id.as_str(),
            workspace.project_id.as_str(),
            chat.agent.as_str(),
            chat.model.as_str()
        )
    );
    assert_eq!(chat.model, "sonnet");
    assert!(feedback.created_ms > 0);

    // A bad argument is a tool error with its reason, and stores nothing.
    let reply = w
        .hub(
            &mcp(),
            &chat.chat_id,
            &call(2, json!({"kind": "praise", "title": "t", "details": ""})),
        )
        .await
        .expect("a reply");
    let (text, is_error) = text_of(&reply);
    assert!(is_error && text.starts_with("kind must be"), "{text}");

    // The chat may send `FEEDBACK_PER_HOUR` in the hour; one more is refused.
    for n in 1..FEEDBACK_PER_HOUR {
        let reply = w
            .hub(&mcp(), &chat.chat_id, &call(10 + n as u64, good.clone()))
            .await
            .expect("a reply");
        assert!(!text_of(&reply).1, "{reply}");
    }
    let reply = w.hub(&mcp(), &chat.chat_id, &call(99, good.clone())).await.expect("a reply");
    assert_eq!(
        text_of(&reply),
        ("Too much feedback from this chat. Try again in an hour.".to_string(), true)
    );
    let stored = w.stored(|s| s.list_feedback());
    assert_eq!(stored.len(), FEEDBACK_PER_HOUR);

    // Another chat has its own count.
    let other = w.chat(&workspace.workspace_id).await;
    let reply = w.hub(&mcp(), &other.chat_id, &call(1, good)).await.expect("a reply");
    assert!(!text_of(&reply).1, "{reply}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e1001_update_feedback_moves_any_state_to_any_state() {
    let w = P4World::new().await;
    let workspace = w.workspace("accra").await;
    let chat = w.chat(&workspace.workspace_id).await;
    let arguments = json!({"kind": "error", "title": "git failed", "details": "exit 128"});
    w.hub(&mcp(), &chat.chat_id, &call(1, arguments)).await.expect("a reply");
    let feedback_id = w.stored(|s| s.list_feedback())[0].feedback_id.clone();

    for state in [pb::FeedbackState::Accepted, pb::FeedbackState::Dropped, pb::FeedbackState::New] {
        let update = Body::UpdateFeedback(pb::UpdateFeedback {
            feedback_id: feedback_id.clone(),
            state: state as i32,
        });
        match w.run(update).await {
            Ok(Outcome::Feedback(feedback)) => {
                assert_eq!(feedback.state(), state);
                assert_eq!(feedback.title, "git failed");
            }
            other => panic!("feedback: {other:?}"),
        }
    }
    let unspecified = Body::UpdateFeedback(pb::UpdateFeedback {
        feedback_id: feedback_id.clone(),
        state: pb::FeedbackState::Unspecified as i32,
    });
    assert_eq!(w.refused(&app(), unspecified).await.code, ErrorCode::InvalidArgument as i32);
    let unknown = Body::UpdateFeedback(pb::UpdateFeedback {
        feedback_id: new_id(),
        state: pb::FeedbackState::Accepted as i32,
    });
    assert_eq!(w.refused(&app(), unknown).await.code, ErrorCode::NotFound as i32);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1001_the_voice_key_is_set_on_the_host_only_and_start_voice_needs_it() {
    let w = P4World::new().await;
    let set = |api_key: &str| {
        Body::SetVoiceKey(pb::SetVoiceKey {
            api_key: api_key.to_string(),
            agent_id: "agent_test".into(),
        })
    };
    // A phone over the tailnet may not set it.
    let refused = w.refused(&app(), set("test-voice-key")).await;
    assert_eq!(
        (refused.code, refused.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "Use the tool on the host.")
    );
    let off = w.refused(&app(), Body::StartVoice(pb::StartVoice {})).await;
    assert_eq!(
        (off.code, off.message.as_str()),
        (ErrorCode::NotFound as i32, "Voice is off on this host. Run: bastion voice key")
    );

    // The tool on the host sets the first key: mode 0600.
    assert!(matches!(w.exec(&cli(), set("test-voice-key")).await, Ok(Outcome::Done(_))));
    let file = w.paths().voice_file();
    assert_eq!(std::fs::metadata(&file).expect("the file").permissions().mode() & 0o777, 0o600);
    // Then the tool (an agent on the host can run it) neither changes it nor turns voice off.
    let key_is_set = "A voice key is set. Change it from the app, or delete state/voice.json on the host.";
    for api_key in ["other-test-key", ""] {
        let refused = w.refused(&cli(), set(api_key)).await;
        assert_eq!(
            (refused.code, refused.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, key_is_set)
        );
        assert!(file.exists());
    }
    // The app on the local socket keeps its rules: an empty key removes it.
    assert!(matches!(w.exec(&local_app(), set("")).await, Ok(Outcome::Done(_))));
    assert!(!file.exists());
}

/// An agent on the host can speak as the device `cli`: it neither reads nor
/// writes the owner's ideas and feedback, nor opens a voice session
/// (CONTRACTS-10.md 2.2, the lead's change of 21 Nov). It sends feedback
/// through the hub tool only.
#[tokio::test(flavor = "multi_thread")]
async fn e1001_the_tool_on_the_host_is_refused_the_owners_data() {
    let w = P4World::new().await;
    let idea_id = new_id();
    idea_of(w.exec(&app(), save(&idea_id, 1_000)).await);
    for body in [
        save(&new_id(), 2_000),
        Body::ListIdeas(pb::ListIdeas {}),
        Body::ReadIdea(pb::ReadIdea { idea_id: idea_id.clone() }),
        Body::ListFeedback(pb::ListFeedback {}),
        Body::UpdateFeedback(pb::UpdateFeedback {
            feedback_id: new_id(),
            state: pb::FeedbackState::Accepted as i32,
        }),
        Body::StartVoice(pb::StartVoice {}),
    ] {
        let refused = w.refused(&cli(), body.clone()).await;
        assert_eq!(
            (refused.code, refused.message.as_str()),
            (ErrorCode::FailedPrecondition as i32, "Use the app."),
            "{body:?}"
        );
    }
    // Nothing was planted.
    assert_eq!(w.stored(|s| s.list_ideas()).len(), 1);
    // The app on the local socket is no `cli`: it reads them.
    assert!(matches!(
        w.exec(&local_app(), Body::ListIdeas(pb::ListIdeas {})).await,
        Ok(Outcome::Ideas(list)) if list.ideas.len() == 1
    ));
}

#[test]
fn e1001_the_commands_of_part_10_need_protocol_2() {
    for body in [
        Body::SaveIdea(pb::SaveIdea::default()),
        Body::ListIdeas(pb::ListIdeas {}),
        Body::ListFeedback(pb::ListFeedback {}),
        Body::UpdateFeedback(pb::UpdateFeedback::default()),
        Body::SetVoiceKey(pb::SetVoiceKey::default()),
        Body::StartVoice(pb::StartVoice {}),
        Body::ReadIdea(pb::ReadIdea::default()),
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
