//! A private snapshot of tool calls through an observed chat sequence.
use super::{AgentKind, Arc, Chat, Engine, EngineError, ErrorCode, EventBody, HashMap, failed, is_valid_id, pb, read};
use crate::logs::redact::hide;
use bastion_agent::claude::decode::CUT_INPUT;
use bastion_core::limits::EVENT_NAME_MAX_BYTES;

fn unavailable() -> EngineError {
    failed(ErrorCode::FailedPrecondition, "This tool history is no longer available.")
}

impl Engine {
    // Called on a blocking worker. Release both locks before decoding the page.
    fn recent_owner(&self, chat: &Arc<Chat>, target: &pb::ReadRecentTools) -> Result<(AgentKind, String, u64), EngineError> {
        let st = chat.state.blocking_lock();
        let row = &st.row;
        // The live sequence advances during a turn. SQLite can still hold the previous turn's end.
        if row.chat_id != target.chat_id
            || row.workspace_id != target.workspace_id
            || row.created_ms != target.chat_created_ms
            || row.last_seq < target.through_seq
            || !Arc::ptr_eq(chat, &self.chat(&target.chat_id).map_err(|_| unavailable())?)
        {
            return Err(unavailable());
        }
        self.store(|store| {
            let Some(workspace) = store.workspace(&target.workspace_id)? else {
                return Ok(None);
            };
            let Some(saved) = store.chat(&target.chat_id)? else {
                return Ok(None);
            };
            if workspace.workspace_id != target.workspace_id
                || workspace.state() != pb::WorkspaceState::Ready
                || workspace.archived_ms != 0
                || workspace.moved_ms != 0
                || !workspace.move_id.is_empty()
                || !workspace.moved_to_host_id.is_empty()
                || saved.chat_id != row.chat_id
                || saved.workspace_id != row.workspace_id
                || saved.created_ms != row.created_ms
                || saved.cuts != row.cuts
                || saved.agent != row.agent
            {
                return Ok(None);
            }
            Ok(Some((st.decoder.kind(), workspace.project_id, workspace.created_ms)))
        })
        .map_err(|_| unavailable())?
        .ok_or_else(unavailable)
    }

    pub(crate) fn read_recent_tools(&self, target: pb::ReadRecentTools) -> Result<pb::RecentTools, EngineError> {
        self.with_recent_chat(&target, |chat, kind| {
            let page =
                read::page(&self.inner.options.store, &chat.dir, kind, &target.chat_id, target.through_seq).map_err(|_| unavailable())?;
            project(&target, &page)
        })
    }

    pub(super) fn with_recent_chat<T>(
        &self,
        target: &pb::ReadRecentTools,
        read: impl FnOnce(&Chat, AgentKind) -> Result<T, EngineError>,
    ) -> Result<T, EngineError> {
        if !is_valid_id(&target.workspace_id)
            || !is_valid_id(&target.chat_id)
            || target.chat_created_ms == 0
            || !(1..u64::MAX).contains(&target.through_seq)
        {
            return Err(EngineError::invalid("Choose a chat with recorded events."));
        }
        let chat = self.chat(&target.chat_id).map_err(|_| unavailable())?;
        let owner = self.recent_owner(&chat, target)?;
        let recent = read(&chat, owner.0)?;
        if self.recent_owner(&chat, target)? != owner {
            return Err(unavailable());
        }
        Ok(recent)
    }
}

pub(super) fn valid_event_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= EVENT_NAME_MAX_BYTES
        && !id.chars().any(|c| {
            c.is_control()
                || c.is_whitespace()
                || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
        && hide(id) == id
}

pub(super) fn valid_page(page: &pb::EventList, through: u64) -> bool {
    page.first_seq > 0
        && page.events.last().map(|event| event.seq) == Some(through)
        && page.events.iter().enumerate().all(|(offset, event)| {
            event.seq.checked_sub(page.first_seq) == Some(offset as u64) && event.raw_ref.is_some() && event.body.is_some()
        })
}

fn project(target: &pb::ReadRecentTools, page: &pb::EventList) -> Result<pb::RecentTools, EngineError> {
    if !valid_page(page, target.through_seq) {
        return Err(unavailable());
    }
    let mut result = pb::RecentTools {
        target: Some(target.clone()),
        first_seq: page.first_seq,
        events: Vec::new(),
    };
    // A non-tool item also claims its ID, including an item excluded from the reply.
    struct Identity<'a> {
        first: &'a pb::Item,
        turn: &'a str,
        started: bool,
        ended: bool,
    }
    let mut identities = HashMap::new();
    for event in &page.events {
        let item = match &event.body {
            Some(EventBody::ItemStarted(value)) => &value.item,
            Some(EventBody::ItemUpdated(value)) => &value.item,
            Some(EventBody::ItemCompleted(value)) => &value.item,
            None => return Err(unavailable()),
            _ => continue,
        }
        .as_ref()
        .ok_or_else(unavailable)?;
        if event.item_id != item.item_id {
            return Err(unavailable());
        }
        let seen = identities.entry(&item.item_id).or_insert(Identity {
            first: item,
            turn: &event.turn_id,
            started: false,
            ended: false,
        });
        if seen.first.kind != item.kind {
            return Err(unavailable());
        }
        if item.kind() != pb::ItemKind::ToolCall {
            continue;
        }
        if seen.ended
            || seen.turn != event.turn_id
            || seen.first.tool_kind != item.tool_kind
            || item.redacted
            || item.tool_kind() == pb::ToolKind::Unspecified
            || item.status() == pb::ToolStatus::Unspecified
            || !valid_event_id(&item.item_id)
            || !valid_event_id(&event.turn_id)
        {
            return Err(unavailable());
        }
        let completed = matches!(event.body, Some(EventBody::ItemCompleted(_)));
        if completed && item.status() == pb::ToolStatus::Running {
            if seen.started {
                return Err(unavailable());
            }
            seen.started = true;
        }
        seen.ended = completed
            && matches!(
                item.status(),
                pb::ToolStatus::Completed | pb::ToolStatus::Failed | pb::ToolStatus::Declined | pb::ToolStatus::Cancelled
            );
        let item = Some(safe_item(item, seen.ended));
        let body = match event.body {
            Some(EventBody::ItemStarted(_)) => EventBody::ItemStarted(pb::ItemStarted { item }),
            Some(EventBody::ItemUpdated(_)) => EventBody::ItemUpdated(pb::ItemUpdated { item }),
            _ => EventBody::ItemCompleted(pb::ItemCompleted { item }),
        };
        result.events.push(pb::AgentEvent {
            seq: event.seq,
            ts_ms: event.ts_ms,
            turn_id: event.turn_id.clone(),
            item_id: event.item_id.clone(),
            raw_ref: None,
            body: Some(body),
        });
    }
    Ok(result)
}

fn safe_item(item: &pb::Item, ended: bool) -> pb::Item {
    let mut safe = pb::Item {
        item_id: item.item_id.clone(),
        kind: item.kind,
        tool_kind: item.tool_kind,
        status: item.status,
        input_cut: item.input_cut || item.input_json == CUT_INPUT || hide(&item.input_json) != item.input_json,
        output_cut: item.output_cut || (ended && hide(&item.output) != item.output),
        ..Default::default()
    };
    if !safe.input_cut {
        safe.input_json.clone_from(&item.input_json);
    }
    if ended && !safe.output_cut {
        safe.output.clone_from(&item.output);
    }
    safe
}

#[cfg(test)]
mod tests {
    use super::super::world::engine_world::{EngineWorld, PATIENCE};
    use super::super::{Source, new_id, notes};
    use super::*;
    use bastion_core::limits::{ITEM_TEXT_EVENT_MAX_BYTES, READ_EVENTS_MAX_BYTES};
    use bastion_protocol::pb::command::Body;
    use bastion_protocol::pb::command_result::Result as Outcome;
    use serde_json::json;

    type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

    fn tool(status: pb::ToolStatus) -> pb::Item {
        pb::Item {
            item_id: "call".into(),
            kind: pb::ItemKind::ToolCall as i32,
            tool_kind: pb::ToolKind::Read as i32,
            status: status as i32,
            input_json: r#"{"text":"file"}"#.into(),
            output: "result".into(),
            ..Default::default()
        }
    }

    fn event(seq: u64, item: pb::Item) -> pb::AgentEvent {
        pb::AgentEvent {
            seq,
            ts_ms: seq + 10,
            item_id: item.item_id.clone(),
            turn_id: "turn".into(),
            raw_ref: Some(pb::RecordRef { segment: 1, offset: seq }),
            body: Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })),
        }
    }

    #[test]
    fn e3846_keeps_only_complete_unmasked_fields() {
        let visible = tool(pb::ToolStatus::Failed);
        let mut item = visible.clone();
        item.title = "private title".into();
        item.name = "private name".into();
        item.parent_item_id = "parent".into();
        item.text = "other text".into();
        item.blocks.push(pb::PromptBlock::default());
        assert_eq!(safe_item(&item, true), visible);
        assert!(safe_item(&item, false).output.is_empty());
        item.output_cut = true;
        item.input_cut = true;
        let cut = safe_item(&item, true);
        assert!(cut.input_cut && cut.output_cut && cut.input_json.is_empty() && cut.output.is_empty());
        let mut hidden = visible;
        hidden.output = format!("Bearer {}", "x".repeat(32));
        hidden.input_json = json!({"value":hidden.output}).to_string();
        assert_eq!(safe_item(&hidden, true), cut);
    }

    #[test]
    fn e3846_refuses_ambiguous_or_incomplete_pages() {
        let target = pb::ReadRecentTools {
            through_seq: 6,
            ..Default::default()
        };
        let first = event(5, tool(pb::ToolStatus::Running));
        let last = event(6, tool(pb::ToolStatus::Completed));
        let page = pb::EventList {
            first_seq: 5,
            events: vec![first, last],
        };
        assert!(project(&target, &page).is_ok());
        for case in 0..12 {
            let mut bad = page.clone();
            let last = &mut bad.events[1];
            let Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })) = &mut last.body else {
                panic!("missing test item")
            };
            match case {
                0 => bad.first_seq = 4,
                1 => bad.events[0].seq = 4,
                2 => last.seq = 7,
                3 => last.raw_ref = None,
                4 => last.turn_id = "different".into(),
                5 => last.item_id = "other".into(),
                6 => item.redacted = true,
                7 => item.kind = pb::ItemKind::AssistantText as i32,
                8 => item.tool_kind = pb::ToolKind::Edit as i32,
                9 => item.status = pb::ToolStatus::Unspecified as i32,
                10 => item.status = pb::ToolStatus::Running as i32,
                _ => bad.events[0] = event(5, tool(pb::ToolStatus::Failed)),
            }
            assert_eq!(project(&target, &bad), Err(unavailable()), "case {case}");
        }
    }

    async fn journal() -> TestResult<(EngineWorld, pb::ReadRecentTools)> {
        let world = EngineWorld::new("exit 1").await;
        let folder = world.main("history");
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
        let mut st = chat.state.lock().await;
        let prompt = pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("private prompt".into())),
        };
        let note = notes::turn(&new_id(), &new_id(), &[prompt]);
        world.engine.record(&chat, &mut st, Source::Engine, &note)?;
        let mut record = |frame: serde_json::Value| -> TestResult {
            world.engine.record(&chat, &mut st, Source::Agent, &serde_json::to_vec(&frame)?)?;
            Ok(())
        };
        record(json!({"type":"assistant", "message":{"id":"a", "content":[
            {"type":"tool_use","id":"first","name":"Read","input":{"text":"before the page"}}
        ]}}))?;
        for _ in 0..=READ_EVENTS_MAX_BYTES / ITEM_TEXT_EVENT_MAX_BYTES {
            record(json!({"type":"assistant","message":{"id":new_id(),"content":[
                {"type":"text","text":"z".repeat(ITEM_TEXT_EVENT_MAX_BYTES)}
            ]}}))?;
        }
        record(json!({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"first","content":"first result"}]}}))?;
        record(json!({"type":"assistant", "message":{"id":"b", "content":[
            {"type":"thinking","thinking":"private reasoning"},
            {"type":"tool_use","id":"second","name":"Read","input":{"text":"example"}}
        ]}}))?;
        record(json!({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"second","content":"second result"}]}}))?;
        let target = pb::ReadRecentTools {
            workspace_id: row.workspace_id,
            chat_id: row.chat_id,
            chat_created_ms: row.created_ms,
            through_seq: st.row.last_seq,
        };
        Ok((world, target))
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3846_one_page_overlapping_ids_and_no_watch_or_storage() -> TestResult {
        let (world, target) = journal().await?;
        let chat = world.engine.chat(&target.chat_id)?;
        // The engine itself follows each newly created chat for push.
        tokio::time::timeout(PATIENCE, async {
            while chat.events.receiver_count() == 0 {
                tokio::task::yield_now().await;
            }
        })
        .await?;
        let watchers = chat.events.receiver_count();
        let saved = || world.engine.store(|s| s.chat(&target.chat_id));
        let before = saved()?;
        let page = world
            .engine
            .read_events(pb::ReadEvents {
                chat_id: target.chat_id.clone(),
                before_seq: target.through_seq + 1,
            })
            .await?;
        assert!(page.first_seq > 1);
        let command = new_id();
        let earlier = pb::ReadRecentTools {
            through_seq: 1,
            ..target.clone()
        };
        // Both commands enter dispatch before either can finish its first identity check.
        let state = chat.state.lock().await;
        let live = state.chat();
        let (one, two, ()) = tokio::join!(
            world.run_with(&command, Body::ReadRecentTools(target.clone())),
            world.run_with(&command, Body::ReadRecentTools(earlier.clone())),
            async {
                tokio::task::yield_now().await;
                drop(state);
            }
        );
        let (Ok(Outcome::RecentTools(recent)), Ok(Outcome::RecentTools(empty))) = (one, two) else {
            return Err("recent tool read failed".into());
        };
        assert_eq!(empty.target, Some(earlier));
        assert_eq!(empty.first_seq, 1);
        assert!(empty.events.is_empty());
        assert_eq!(recent.target.as_ref(), Some(&target));
        assert_eq!(recent.first_seq, page.first_seq);
        let mut calls = Vec::new();
        for event in &recent.events {
            let Some(EventBody::ItemCompleted(pb::ItemCompleted { item: Some(item) })) = &event.body else {
                return Err("unexpected event".into());
            };
            assert!(event.raw_ref.is_none() && item.name.is_empty() && item.title.is_empty() && item.blocks.is_empty());
            calls.push((
                event.item_id.as_str(),
                item.status(),
                item.input_json.as_str(),
                item.output.as_str(),
            ));
        }
        assert_eq!(
            calls,
            [
                ("first", pb::ToolStatus::Completed, "", "first result"),
                ("second", pb::ToolStatus::Running, r#"{"text":"example"}"#, ""),
                ("second", pb::ToolStatus::Completed, "", "second result"),
            ]
        );
        assert_eq!(chat.events.receiver_count(), watchers);
        assert_eq!(chat.state.lock().await.chat(), live);
        assert_eq!(saved()?, before);
        assert!(world.engine.store(|s| s.stored_result(&command, 0, 0))?.is_none());
        world.registry.shutdown().await;
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3846_rejects_stale_replaced_removed_or_unready_targets() -> TestResult {
        let (world, target) = journal().await?;
        for request in [
            pb::ReadRecentTools {
                workspace_id: new_id(),
                ..target.clone()
            },
            pb::ReadRecentTools {
                chat_id: new_id(),
                ..target.clone()
            },
            pb::ReadRecentTools {
                chat_created_ms: target.chat_created_ms + 1,
                ..target.clone()
            },
            pb::ReadRecentTools {
                through_seq: 0,
                ..target.clone()
            },
            pb::ReadRecentTools {
                through_seq: u64::MAX,
                ..target.clone()
            },
            pb::ReadRecentTools {
                through_seq: target.through_seq + 1,
                ..target.clone()
            },
        ] {
            let Err(error) = world.run(Body::ReadRecentTools(request.clone())).await else {
                return Err("accepted a stale snapshot".into());
            };
            assert!(!error.message.contains(&request.chat_id));
            assert!(!error.message.contains(&request.workspace_id));
        }
        for state in [pb::WorkspaceState::Archived, pb::WorkspaceState::Moved] {
            world.set_state(&target.workspace_id, state);
            assert!(world.run(Body::ReadRecentTools(target.clone())).await.is_err());
        }
        world.set_state(&target.workspace_id, pb::WorkspaceState::Ready);
        world.engine.forget_chats_of(&target.workspace_id);
        assert!(world.run(Body::ReadRecentTools(target)).await.is_err());
        world.registry.shutdown().await;
        Ok(())
    }
}
