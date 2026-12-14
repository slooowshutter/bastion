//! An explicit read of one indexed turn. No transcript or subscription.
use super::read::{Origin, read_stored_with_frames};
use super::{
    AgentKind, Block, ChatTurnRow, Engine, EngineError, ErrorCode, EventBody, PROMPT_PREVIEW_MAX_BYTES, decoder_version, failed,
    is_valid_id, pb, read_kind,
};
use bastion_core::limits::EVENT_NAME_MAX_BYTES;
use bastion_core::text::shorten;
use serde_json::Value;

fn unavailable() -> EngineError {
    failed(ErrorCode::FailedPrecondition, "This recorded turn is no longer available.")
}

fn valid(target: &pb::ReadTurnPreview) -> bool {
    is_valid_id(&target.workspace_id)
        && is_valid_id(&target.chat_id)
        && target.chat_created_ms > 0
        && target.usage_ms >= target.chat_created_ms
        && target.outcome() != pb::TurnStatus::Unspecified
        && !target.turn_id.is_empty()
        && target.turn_id.len() <= EVENT_NAME_MAX_BYTES
        && !target.turn_id.chars().any(|c| {
            c.is_control()
                || c.is_whitespace()
                || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
}

impl Engine {
    // The store lock covers the index and its owner, never the journal read.
    fn preview_index(&self, target: &pb::ReadTurnPreview) -> Result<(ChatTurnRow, AgentKind, u64), EngineError> {
        let found = self
            .store(|s| {
                let Some(workspace) = s.workspace(&target.workspace_id)? else {
                    return Ok(None);
                };
                let Some(chat) = s.chat(&target.chat_id)? else { return Ok(None) };
                if workspace.workspace_id != target.workspace_id
                    || workspace.state() != pb::WorkspaceState::Ready
                    || workspace.archived_ms != 0
                    || workspace.moved_ms != 0
                    || !workspace.move_id.is_empty()
                    || !workspace.moved_to_host_id.is_empty()
                    || chat.chat_id != target.chat_id
                    || chat.workspace_id != target.workspace_id
                    || chat.created_ms != target.chat_created_ms
                {
                    return Ok(None);
                }
                let Some((turn, next)) = s.unique_chat_turn(&chat.chat_id, &target.turn_id)? else {
                    return Ok(None);
                };
                // A later turn can already be indexed before its end updates last_seq.
                let last = next.map_or(chat.last_seq, |seq| chat.last_seq.min(seq.saturating_sub(1)));
                Ok(Some((turn, read_kind(s, &chat.agent), last)))
            })
            .map_err(|_| unavailable())?;
        let (turn, kind, last) = found.ok_or_else(unavailable)?;
        let kind = kind.map_err(|_| unavailable())?;
        if turn.chat_id != target.chat_id
            || turn.turn_id != target.turn_id
            || turn.turn_no == 0
            || turn.segment == 0
            || turn.first_seq == 0
            || turn.first_seq > last
            || turn.decoder_version != decoder_version(kind)
        {
            return Err(unavailable());
        }
        Ok((turn, kind, last))
    }

    pub(crate) fn read_turn_preview(&self, target: pb::ReadTurnPreview) -> Result<pb::TurnPreview, EngineError> {
        if !valid(&target) {
            return Err(EngineError::invalid("Choose a recorded turn from the usage report."));
        }
        let chat = self.chat(&target.chat_id).map_err(|_| unavailable())?;
        if chat.workspace_id != target.workspace_id {
            return Err(unavailable());
        }
        let (turn, kind, last) = self.preview_index(&target)?;
        let origin = Origin::of(kind, Some(&turn)).map_err(|_| unavailable())?;
        let mut preview = Preview::default();
        let end = read_stored_with_frames(&chat.dir, origin, last, |event, frame| {
            if event.turn_id != target.turn_id {
                return false;
            }
            if event.seq == turn.first_seq {
                return matches!(event.body, Some(EventBody::TurnStarted(_)))
                    && frame.and_then(|note| note.get("turn_id")).and_then(Value::as_str) == Some(target.turn_id.as_str());
            }
            preview.receive(event, frame, &target)
        })
        .map_err(|_| unavailable())?;
        if !preview.complete {
            return Err(unavailable());
        }
        // An archive, move or index repair could have overlapped the read.
        let (current, current_kind, current_last) = self.preview_index(&target)?;
        if current != turn || current_kind != kind || current_last < end {
            return Err(unavailable());
        }
        preview.reply.target = Some(target);
        Ok(preview.reply)
    }
}

#[derive(Default)]
struct Preview {
    reply: pb::TurnPreview,
    prompt_seen: bool,
    response_seen: bool,
    usage_ms: Option<u64>,
    complete: bool,
}

impl Preview {
    fn receive(&mut self, event: pb::AgentEvent, frame: Option<&Value>, target: &pb::ReadTurnPreview) -> bool {
        match event.body {
            None | Some(EventBody::TurnStarted(_)) => return false,
            Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })) => {
                let nested = frame
                    .and_then(|value| value.get("parent_tool_use_id"))
                    .is_some_and(|parent| !parent.is_null() && parent.as_str() != Some(""));
                if !nested && !item.synthetic && !item.redacted && item.parent_item_id.is_empty() {
                    self.message(item);
                }
            }
            // As in usage::fold, a context-only update does not replace the
            // last turn amounts. Their time may differ from completion.
            Some(EventBody::UsageUpdated(usage)) if !usage.turn.is_empty() => self.usage_ms = Some(event.ts_ms),
            Some(EventBody::TurnCompleted(done)) => {
                self.complete = done.status == target.outcome && self.usage_ms == Some(target.usage_ms);
                if self.complete && done.status() == pb::TurnStatus::Failed {
                    (self.reply.failure, self.reply.failure_cut) = field(&done.error_message, false);
                }
                return false;
            }
            _ => {}
        }
        true
    }

    fn message(&mut self, item: pb::Item) {
        match item.kind() {
            pb::ItemKind::UserMessage if !self.prompt_seen => {
                self.prompt_seen = true;
                let mut blocks = Vec::new();
                let mut omitted = item.text_cut;
                for block in item.blocks {
                    match block.block {
                        Some(Block::Text(text)) => blocks.push(text),
                        _ => omitted = true,
                    }
                }
                (self.reply.prompt, self.reply.prompt_cut) = field(&blocks.join("\n"), omitted);
            }
            pb::ItemKind::UserMessage => self.reply.prompt_cut = true,
            pb::ItemKind::AssistantText => {
                (self.reply.response, self.reply.response_cut) = field(&item.text, item.text_cut || self.response_seen);
                self.response_seen = true;
            }
            _ => {}
        }
    }
}

fn field(text: &str, omitted: bool) -> (String, bool) {
    let mut masked = crate::logs::redact::hide(text);
    let cut = shorten(&mut masked, PROMPT_PREVIEW_MAX_BYTES);
    (masked, cut || omitted)
}

#[cfg(test)]
mod tests {
    use super::super::{Source, new_id, notes, rebuild_usage, world::engine_world::EngineWorld};
    use super::*;
    use bastion_protocol::pb::command::Body;
    use bastion_protocol::pb::command_result::Result as Outcome;
    use serde_json::json;

    fn text(value: &str) -> pb::PromptBlock {
        pb::PromptBlock {
            block: Some(Block::Text(value.into())),
        }
    }

    fn long_text() -> String {
        format!(
            "{}Bearer {}",
            " ".repeat(PROMPT_PREVIEW_MAX_BYTES - "Bearer ".len() - 2),
            "x".repeat(PROMPT_PREVIEW_MAX_BYTES)
        )
    }

    #[test]
    fn e3827_masks_before_shortening_and_keeps_cuts_without_substituting_a_message() {
        let (masked, cut) = field(&long_text(), false);
        assert!(cut && masked.ends_with("Bearer **"));
        let (unicode, cut) = field(&format!("{}é", "a".repeat(PROMPT_PREVIEW_MAX_BYTES - 1)), false);
        assert!(cut);
        assert_eq!(unicode.len(), PROMPT_PREVIEW_MAX_BYTES - 1);
        let mut preview = Preview::default();
        preview.message(pb::Item {
            kind: pb::ItemKind::UserMessage as i32,
            text_cut: true,
            ..Default::default()
        });
        preview.message(pb::Item {
            kind: pb::ItemKind::UserMessage as i32,
            blocks: vec![text("later")],
            ..Default::default()
        });
        preview.message(pb::Item {
            kind: pb::ItemKind::AssistantText as i32,
            text_cut: true,
            text: "partial".into(),
            ..Default::default()
        });
        assert!(preview.reply.prompt.is_empty() && preview.reply.prompt_cut);
        assert!(preview.reply.response_cut);
        assert_eq!(preview.reply.response, "partial");
    }

    #[test]
    fn e3827_usage_time_is_the_last_nonempty_report_before_completion() {
        let target = pb::ReadTurnPreview {
            usage_ms: 20,
            outcome: pb::TurnStatus::Failed as i32,
            ..Default::default()
        };
        for time in [10, 20, 30, 40] {
            let mut preview = Preview::default();
            let target = pb::ReadTurnPreview {
                usage_ms: time,
                ..target.clone()
            };
            for ts_ms in [10, 20, 30] {
                let mut usage = pb::UsageUpdated::default();
                if ts_ms != 30 {
                    usage.turn.push(pb::ModelUsage::default());
                }
                let event = pb::AgentEvent {
                    ts_ms,
                    body: Some(EventBody::UsageUpdated(usage)),
                    ..Default::default()
                };
                assert!(preview.receive(event, None, &target));
            }
            assert!(!preview.complete);
            let failure = pb::TurnCompleted {
                status: target.outcome,
                error_message: long_text(),
                ..Default::default()
            };
            let event = pb::AgentEvent {
                ts_ms: 40,
                body: Some(EventBody::TurnCompleted(failure)),
                ..Default::default()
            };
            assert!(!preview.receive(event, None, &target));
            assert_eq!(preview.complete, time == 20);
            assert_eq!(preview.reply.failure_cut, time == 20);
            assert_eq!(preview.reply.failure.ends_with("Bearer **"), time == 20);
        }
    }

    type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

    // Restart over real journal records so the engine builds its own index.
    async fn journal() -> TestResult<(EngineWorld, pb::ReadTurnPreview)> {
        let mut world = EngineWorld::new("exit 1").await;
        let folder = world.main("preview");
        tokio::fs::create_dir_all(&folder).await?;
        let project = world.open(&folder).await;
        let workspace_id = world.only_workspace(&project.project_id).workspace_id;
        let row = world
            .engine
            .create_chat(pb::CreateChat {
                workspace_id: workspace_id.clone(),
                ..Default::default()
            })
            .await?;
        let target = pb::ReadTurnPreview {
            workspace_id,
            chat_id: row.chat_id,
            chat_created_ms: row.created_ms,
            turn_id: "café".into(),
            usage_ms: row.created_ms + 1,
            outcome: pb::TurnStatus::Completed as i32,
        };
        {
            let chat = world.engine.chat(&target.chat_id)?;
            let mut state = chat.state.lock().await;
            tokio::task::block_in_place(|| -> TestResult {
                let journal = &mut state.journal;
                let attachment = pb::Attachment {
                    path: "excluded".into(),
                    media_type: "excluded".into(),
                };
                let blocks = [
                    text("Question"),
                    pb::PromptBlock {
                        block: Some(Block::Attachment(attachment)),
                    },
                    text("more"),
                ];
                let times = target.usage_ms;
                for (i, id) in ["before", &target.turn_id, "after", "no-usage", "unfinished"]
                    .into_iter()
                    .enumerate()
                {
                    let prompt = [text(id)];
                    let items = if id == target.turn_id { &blocks[..] } else { &prompt[..] };
                    journal.append(Source::Engine, times, &notes::turn(id, &new_id(), items))?;
                    let mut agent = |value: Value| journal.append(Source::Agent, times, value.to_string().as_bytes());
                    agent(json!({"type":"assistant", "message":{"id":id, "content":[{"type":"text", "text":id}]}}))?;
                    if id == "unfinished" {
                        break;
                    }
                    if id == target.turn_id {
                        agent(json!({"type":"user","message":{"content":"synthetic"}}))?;
                        agent(json!({"type":"assistant","message":{"id":id,"content":[
                            {"type":"text","text":"Answer"},
                            {"type":"thinking","thinking":"reasoning"},
                            {"type":"tool_use","id":"call","name":"read","input":{"text":"tool input"}}
                        ]}}))?;
                        agent(
                            json!({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"call","content":"tool output"}]}}),
                        )?;
                        agent(
                            json!({"type":"assistant","parent_tool_use_id":"call","message":{"id":id,"content":[{"type":"text","text":"nested"}]}}),
                        )?;
                    }
                    let mut result = json!({"type":"result","subtype":"success","result":"excluded"});
                    if id != "no-usage" {
                        result["modelUsage"] = json!({"model":{"inputTokens":i+1}});
                    }
                    agent(result)?;
                }
                journal.sync()?;
                Ok(())
            })?;
        }
        world.restart(false).await;
        let id = target.chat_id.clone();
        world
            .engine
            .store_blocking(move |engine| engine.store(|s| Ok(rebuild_usage(s, engine.paths(), &id)))?)
            .await?;
        Ok((world, target))
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3827_replays_only_the_exact_turn_and_never_stores_or_reuses_the_reply() -> TestResult {
        let (world, target) = journal().await?;
        let snapshot = || world.engine.store(|s| s.chat(&target.chat_id));
        let before = snapshot()?;
        let command = new_id();
        let reply = world.run_with(&command, Body::ReadTurnPreview(target.clone())).await;
        let Ok(Outcome::TurnPreview(preview)) = reply else {
            return Err("preview unavailable".into());
        };
        assert_eq!(preview.target.as_ref(), Some(&target));
        assert_eq!(preview.prompt, "Question\nmore");
        assert_eq!(preview.response, "Answer");
        assert!(preview.prompt_cut && preview.response_cut);
        assert!(preview.failure.is_empty() && !preview.failure_cut);
        assert_eq!(snapshot()?, before);
        assert!(world.engine.store(|s| s.stored_result(&command, 0, 0))?.is_none());
        for state in [pb::WorkspaceState::Archived, pb::WorkspaceState::Moved] {
            world.set_state(&target.workspace_id, state);
            assert!(world.run_with(&command, Body::ReadTurnPreview(target.clone())).await.is_err());
        }
        world.registry.shutdown().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3827_rejects_missing_incomplete_changed_and_ambiguous_evidence() -> TestResult {
        let (world, target) = journal().await?;
        for request in [
            pb::ReadTurnPreview {
                workspace_id: new_id(),
                ..target.clone()
            },
            pb::ReadTurnPreview {
                chat_id: new_id(),
                ..target.clone()
            },
            pb::ReadTurnPreview {
                chat_created_ms: target.chat_created_ms - 1,
                ..target.clone()
            },
            pb::ReadTurnPreview {
                usage_ms: target.usage_ms + 1,
                ..target.clone()
            },
            pb::ReadTurnPreview {
                outcome: pb::TurnStatus::Failed as i32,
                ..target.clone()
            },
            pb::ReadTurnPreview {
                outcome: 99,
                ..target.clone()
            },
            pb::ReadTurnPreview {
                turn_id: "cafe\u{301}".into(),
                ..target.clone()
            },
            pb::ReadTurnPreview {
                turn_id: "no-usage".into(),
                ..target.clone()
            },
            pb::ReadTurnPreview {
                turn_id: "unfinished".into(),
                ..target.clone()
            },
        ] {
            let Err(error) = world.run(Body::ReadTurnPreview(request.clone())).await else {
                return Err("stale preview".into());
            };
            assert!(!error.message.contains(&request.turn_id));
            assert!(!error.message.contains(&request.chat_id));
        }
        let (mut indexed, next) = world
            .engine
            .store(|s| s.unique_chat_turn(&target.chat_id, &target.turn_id))?
            .ok_or("missing index")?;
        assert!(next.is_some_and(|seq| seq > indexed.first_seq));
        indexed.turn_no += 10;
        world.engine.store(|s| s.insert_chat_turn(&indexed))?;
        assert!(
            world
                .engine
                .store(|s| s.unique_chat_turn(&target.chat_id, &target.turn_id))?
                .is_none()
        );
        assert!(world.run(Body::ReadTurnPreview(target)).await.is_err());
        world.registry.shutdown().await;
        Ok(())
    }
}
