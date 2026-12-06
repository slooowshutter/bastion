//! Card S3001 (CONTRACTS-30.md 2.1): who wrote a prompt. The notes `prompt`
//! and `turn` carry the author, and every decoder gives it in
//! `PromptEvent.author`. A prompt of the owner is the note and the event of
//! before part 30.

use bastion_agent::decode::{AgentKind, AnyDecoder};
use bastion_agent::{RecordRef, Source, notes};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use bastion_protocol::pb::prompt_block::Block;
use prost::Message;
use serde_json::json;

fn text(text: &str) -> Vec<pb::PromptBlock> {
    vec![pb::PromptBlock {
        block: Some(Block::Text(text.to_string())),
    }]
}

/// The `PromptEvent`s that a decoder of `kind` makes of these notes.
fn prompts(kind: AgentKind, records: &[Vec<u8>]) -> Vec<pb::PromptEvent> {
    let mut decoder = AnyDecoder::new(kind);
    let mut found = Vec::new();
    for (n, note) in records.iter().enumerate() {
        let at = RecordRef {
            segment: 1,
            offset: 1_000 * (n as u64 + 1),
        };
        for event in decoder.push(Source::Engine, 5_000, note, Some(at)) {
            if let Some(Body::Prompt(prompt)) = event.body {
                found.push(prompt);
            }
        }
    }
    found
}

#[test]
fn s3001_the_note_of_a_prompt_of_the_owner_is_the_note_of_before() {
    let blocks = text("Fix the login.");
    // Byte for byte what the engine wrote before part 30.
    let before = json!({ "bastion": "prompt", "prompt_id": "p1", "blocks": notes::blocks_value(&blocks) })
        .to_string()
        .into_bytes();
    assert_eq!(notes::prompt("p1", &blocks), before);
    assert_eq!(notes::prompt_by("p1", &blocks, ""), before);
    let before = json!({
        "bastion": "turn",
        "turn_id": "t1",
        "prompt_id": "p1",
        "blocks": notes::blocks_value(&blocks),
    })
    .to_string()
    .into_bytes();
    assert_eq!(notes::turn("t1", "p1", &blocks), before);
    assert_eq!(notes::turn_by("t1", "p1", &blocks, ""), before);

    // Another author is one key more, and the reader gives it back.
    for author in ["chief", "bastion"] {
        for note in [notes::prompt_by("p1", &blocks, author), notes::turn_by("t1", "p1", &blocks, author)] {
            let note: serde_json::Value = serde_json::from_slice(&note).expect("JSON");
            assert_eq!(note["author"], json!(author));
            assert_eq!(notes::author_of(&note), author);
            assert_eq!(notes::blocks_of(&note["blocks"]), blocks);
        }
    }
    let owner: serde_json::Value = serde_json::from_slice(&notes::prompt("p1", &blocks)).expect("JSON");
    assert!(owner.get("author").is_none());
    assert_eq!(notes::author_of(&owner), "");
    assert_eq!(notes::author_of(&json!({ "author": 7 })), "", "a wrong value is no author");
}

#[test]
fn s3001_every_decoder_gives_the_author_of_a_prompt() {
    for kind in [AgentKind::Claude, AgentKind::Codex, AgentKind::Acp] {
        for author in ["", "chief", "bastion"] {
            let blocks = text("From Chief, the owner's main agent, for the owner:\n\nAdd a test.");
            let found = prompts(
                kind,
                &[
                    notes::prompt_by("p1", &blocks, author),
                    notes::turn_by("t1", "p1", &blocks, author),
                    notes::prompt_by("p2", &blocks, author),
                    notes::cancel("p2"),
                ],
            );
            let states: Vec<(String, pb::PromptState, String)> = found
                .iter()
                .map(|prompt| (prompt.prompt_id.clone(), prompt.state(), prompt.author.clone()))
                .collect();
            assert_eq!(
                states,
                [
                    ("p1".to_string(), pb::PromptState::Accepted, author.to_string()),
                    ("p1".to_string(), pb::PromptState::Delivered, author.to_string()),
                    ("p2".to_string(), pb::PromptState::Accepted, author.to_string()),
                    // The note of a cancel names the prompt only.
                    ("p2".to_string(), pb::PromptState::Cancelled, String::new()),
                ],
                "{kind:?} {author}"
            );
            assert_eq!(found[0].blocks, blocks, "the line is part of the text");
        }
        // A prompt of the owner is the event of before part 30, with no
        // field 5 in its bytes.
        let owner = prompts(kind, &[notes::prompt("p1", &text("Fix it."))]).remove(0);
        let before = pb::PromptEvent {
            prompt_id: "p1".into(),
            state: pb::PromptState::Accepted as i32,
            blocks: text("Fix it."),
            ..Default::default()
        };
        assert_eq!(owner.encode_to_vec(), before.encode_to_vec());
    }
    // An author of a journal that is too long for an event is cut, as a name.
    let long = "x".repeat(10_000);
    let found = prompts(AgentKind::Claude, &[notes::prompt_by("p1", &text("a"), &long)]);
    assert_eq!(found[0].author.len(), bastion_core::limits::EVENT_NAME_MAX_BYTES);
}
