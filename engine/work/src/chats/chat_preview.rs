//! One safe line for a particular chat at the position its owner saw.
use super::{Engine, EngineError, ErrorCode, EventBody, failed, pb, read, recent_tools};
use crate::logs::redact;
use bastion_core::{limits::TITLE_MAX_BYTES, text::head};
use serde_json::Value;

fn unavailable() -> EngineError {
    failed(ErrorCode::FailedPrecondition, "This recorded reply is no longer available.")
}

impl Engine {
    pub(crate) fn read_chat_preview(&self, target: pb::ReadChatPreview) -> Result<pb::ChatPreview, EngineError> {
        let cursor = pb::ReadRecentTools {
            workspace_id: target.workspace_id.clone(),
            chat_id: target.chat_id.clone(),
            chat_created_ms: target.chat_created_ms,
            through_seq: target.through_seq,
        };
        self.with_recent_chat(&cursor, |chat, kind| {
            // Claude's stored assistant text omits its parent. Inspect the
            // original frame in the same pass, retaining only a sequence.
            let mut latest = 0;
            let page = read::page_with_frames(
                &self.inner.options.store,
                &chat.dir,
                kind,
                &cursor.chat_id,
                cursor.through_seq,
                |event, frame| {
                    if event.seq > latest && top_level(event, frame) {
                        latest = event.seq;
                    }
                },
            )
            .map_err(|_| unavailable())?;
            preview(target, &page, latest)
        })
    }
}

fn top_level(event: &pb::AgentEvent, frame: Option<&Value>) -> bool {
    let Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })) = &event.body else {
        return false;
    };
    item.kind() == pb::ItemKind::AssistantText
        && item.parent_item_id.is_empty()
        && frame.is_some_and(|value| {
            value
                .get("parent_tool_use_id")
                .is_none_or(|parent| parent.is_null() || parent.as_str() == Some(""))
        })
}

fn preview(target: pb::ReadChatPreview, page: &pb::EventList, latest: u64) -> Result<pb::ChatPreview, EngineError> {
    if !recent_tools::valid_page(page, target.through_seq) {
        return Err(unavailable());
    }
    let mut reply = pb::ChatPreview {
        target: Some(target),
        ..Default::default()
    };
    let Some(event) = page.events.iter().find(|event| event.seq == latest) else {
        return Ok(reply);
    };
    let Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })) = &event.body else {
        return Err(unavailable());
    };
    if event.item_id != item.item_id || !recent_tools::valid_event_id(&item.item_id) || !recent_tools::valid_event_id(&event.turn_id) {
        return Err(unavailable());
    }
    if page.events.iter().any(|other| {
        other.seq > latest
            && other.turn_id == event.turn_id
            && matches!(&other.body, Some(EventBody::TurnCompleted(done)) if done.status() != pb::TurnStatus::Completed)
    }) {
        return Ok(reply);
    }
    if let Some(line) = safe_line(item) {
        reply.reply_seq = event.seq;
        reply.line = line.to_owned();
    }
    Ok(reply)
}

fn safe_line(item: &pb::Item) -> Option<&str> {
    if item.synthetic || item.redacted || item.text_cut || !item.blocks.is_empty() || item.status != pb::ToolStatus::Unspecified as i32 {
        return None;
    }
    let line = item.text.lines().find(|line| !line.trim().is_empty())?;
    if line
        .chars()
        .any(|c| c.is_control() || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
        || redact::line(line.as_bytes()) != line.as_bytes()
        || has_link(line)
    {
        return None;
    }
    Some(head(line.trim(), TITLE_MAX_BYTES).trim_end())
}

// Keep only plain prose. This also excludes scheme-relative addresses,
// Markdown links and bare hosts, even when the link extends beyond the cut.
fn has_link(line: &str) -> bool {
    line.contains("//")
        || line.contains("](")
        || line.split_whitespace().any(|word| {
            word.split_once(':')
                .is_some_and(|(key, rest)| !rest.is_empty() && key.ends_with(char::is_alphabetic))
                || word
                    .match_indices('.')
                    .any(|(at, _)| word[..at].ends_with(char::is_alphanumeric) && word[at + 1..].starts_with(char::is_alphanumeric))
        })
}

#[cfg(test)]
mod tests {
    use super::super::world::engine_world::{EngineWorld, PATIENCE};
    use super::super::{Source, new_id, notes};
    use super::*;
    use bastion_protocol::pb::{command::Body, command_result::Result as Outcome};
    use serde_json::json;

    type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

    fn item(text: &str) -> pb::Item {
        pb::Item {
            item_id: "answer".into(),
            kind: pb::ItemKind::AssistantText as i32,
            text: text.into(),
            ..Default::default()
        }
    }

    fn event(seq: u64, item: pb::Item) -> pb::AgentEvent {
        pb::AgentEvent {
            seq,
            turn_id: "turn".into(),
            item_id: item.item_id.clone(),
            raw_ref: Some(pb::RecordRef { segment: 1, offset: seq }),
            body: Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })),
            ..Default::default()
        }
    }

    #[test]
    fn e3867_only_the_first_visible_line_and_never_a_cut_or_sensitive_prefix() {
        assert_eq!(safe_line(&item("  \r\n   Ready now.   \nAnother line")), Some("Ready now."));
        let prefix = "A".repeat(TITLE_MAX_BYTES - 1);
        assert_eq!(safe_line(&item(&format!("{prefix}é"))), Some(prefix.as_str()));
        for value in [
            "",
            " \n ",
            "Status\tclipped",
            "Text\u{202e}reversed",
            "New\u{2069} direction",
            "Two\u{2028}lines",
            "https://example.invalid",
            "MAILTO:owner@example.invalid",
            "Read [this](local)",
            "example.invalid",
            &format!("{prefix} first header"),
            &format!("{prefix} then https://example.invalid"),
        ] {
            assert!(safe_line(&item(value)).is_none());
        }
        let mut answer = item("Reply");
        answer.redacted = true;
        assert!(safe_line(&answer).is_none());
        answer.redacted = false;
        answer.text_cut = true;
        assert!(safe_line(&answer).is_none());
        answer.text_cut = false;
        answer.synthetic = true;
        assert!(safe_line(&answer).is_none());
        answer.synthetic = false;
        answer.blocks.push(pb::PromptBlock::default());
        assert!(safe_line(&answer).is_none());
    }

    #[test]
    fn e3867_validates_the_whole_page_and_never_substitutes_an_older_reply() -> TestResult {
        let target = pb::ReadChatPreview {
            through_seq: 5,
            ..Default::default()
        };
        let empty = pb::ChatPreview {
            target: Some(target.clone()),
            ..Default::default()
        };
        let mut page = pb::EventList {
            first_seq: 4,
            events: vec![event(4, item("Older reply")), event(5, item("   "))],
        };
        assert_eq!(preview(target.clone(), &page, 5)?, empty);
        assert_eq!(preview(target.clone(), &page, 3)?, empty);
        page.events[1].body = Some(EventBody::TurnCompleted(pb::TurnCompleted {
            status: pb::TurnStatus::Failed as i32,
            ..Default::default()
        }));
        assert_eq!(preview(target.clone(), &page, 4)?, empty);
        for case in 0..6 {
            let mut bad = page.clone();
            match case {
                0 => bad.first_seq = 0,
                1 => bad.events[1].seq += 1,
                2 => bad.events[0].seq = 5,
                3 => bad.events[0].raw_ref = None,
                4 => bad.events[0].item_id = "wrong".into(),
                _ => bad.events[0].body = None,
            }
            assert_eq!(preview(target.clone(), &bad, 4), Err(unavailable()));
        }
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3867_one_checked_page_keeps_parentage_and_does_not_watch_store_or_share() -> TestResult {
        let world = EngineWorld::new("exit 1").await;
        let folder = world.main("preview");
        tokio::fs::create_dir_all(&folder).await?;
        let project = world.open(&folder).await;
        let row = world
            .engine
            .create_chat(pb::CreateChat {
                workspace_id: world.only_workspace(&project.project_id).workspace_id,
                ..Default::default()
            })
            .await?;
        let chat = world.engine.chat(&row.chat_id)?;
        tokio::time::timeout(PATIENCE, async {
            while chat.events.receiver_count() == 0 {
                tokio::task::yield_now().await;
            }
        })
        .await?;
        let watchers = chat.events.receiver_count();
        let mut st = chat.state.lock().await;
        let note = notes::turn(
            &new_id(),
            &new_id(),
            &[pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text("private prompt".into())),
            }],
        );
        world.engine.record(&chat, &mut st, Source::Engine, &note)?;
        let mut record = |frame: Value| -> TestResult<u64> {
            world.engine.record(&chat, &mut st, Source::Agent, &serde_json::to_vec(&frame)?)?;
            Ok(st.row.last_seq)
        };
        let earlier = record(json!({"type":"assistant","message":{"id":"a","content":[{"type":"text","text":"Earlier response"}]}}))?;
        // The text is the first event of this frame. A usage event follows it.
        let reply_seq = earlier + 1;
        record(json!({"type":"assistant","message":{"id":"b","content":[
            {"type":"text","text":"\n  Review is ready   \nDo not preview this line."}
        ]}}))?;
        record(json!({"type":"assistant","message":{"id":"c","content":[
            {"type":"thinking","thinking":"private reasoning"},
            {"type":"tool_use","id":"worker","name":"Task","input":{"text":"private call"}}
        ]}}))?;
        let through_seq = record(
            json!({"type":"assistant","parent_tool_use_id":"worker","message":{"id":"d","content":[
                {"type":"text","text":"private helper reply"}
            ]}}),
        )?;
        let hidden_seq = record(json!({"type":"assistant","message":{"id":"e","content":[
            {"type":"text","text":"https://example.invalid"}
        ]}}))?;
        let target = pb::ReadChatPreview {
            workspace_id: row.workspace_id,
            chat_id: row.chat_id,
            chat_created_ms: row.created_ms,
            through_seq,
        };
        let saved = || world.engine.store(|s| s.chat(&target.chat_id));
        let before = saved()?;
        let live = st.chat();
        let command = new_id();
        let current = pb::ReadChatPreview {
            through_seq: hidden_seq,
            ..target.clone()
        };
        let (one, two, ()) = tokio::join!(
            world.run_with(&command, Body::ReadChatPreview(current.clone())),
            world.run_with(&command, Body::ReadChatPreview(target.clone())),
            async {
                tokio::task::yield_now().await;
                drop(st);
            }
        );
        let (Ok(Outcome::ChatPreview(empty)), Ok(Outcome::ChatPreview(reply))) = (one, two) else {
            return Err("preview read failed".into());
        };
        assert_eq!(
            empty,
            pb::ChatPreview {
                target: Some(current),
                ..Default::default()
            }
        );
        assert_eq!(
            reply,
            pb::ChatPreview {
                target: Some(target.clone()),
                reply_seq,
                line: "Review is ready".into()
            }
        );
        assert_eq!(chat.events.receiver_count(), watchers);
        assert_eq!(chat.state.lock().await.chat(), live);
        assert_eq!(saved()?, before);
        assert!(world.engine.store(|s| s.stored_result(&command, 0, 0))?.is_none());
        for stale in [
            pb::ReadChatPreview {
                through_seq: hidden_seq + 1,
                ..target.clone()
            },
            pb::ReadChatPreview {
                chat_created_ms: target.chat_created_ms + 1,
                ..target.clone()
            },
            pb::ReadChatPreview {
                workspace_id: new_id(),
                ..target.clone()
            },
        ] {
            assert!(world.run(Body::ReadChatPreview(stale)).await.is_err());
        }
        world.set_state(&target.workspace_id, pb::WorkspaceState::Archived);
        assert!(world.run(Body::ReadChatPreview(target)).await.is_err());
        world.registry.shutdown().await;
        Ok(())
    }
}
