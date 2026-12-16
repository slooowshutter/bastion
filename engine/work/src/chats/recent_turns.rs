//! Recorded intervals from one bounded chat page, without messages or turn IDs.
use super::{Engine, EngineError, ErrorCode, EventBody, HashSet, failed, observe_outcome, pb, read, recent_tools};

fn unavailable() -> EngineError {
    failed(ErrorCode::FailedPrecondition, "These recorded turns are no longer available.")
}

impl Engine {
    pub(crate) fn read_recent_turns(&self, target: pb::ReadRecentTurns) -> Result<pb::RecentTurns, EngineError> {
        let cursor = pb::ReadRecentTools {
            workspace_id: target.workspace_id.clone(),
            chat_id: target.chat_id.clone(),
            chat_created_ms: target.chat_created_ms,
            through_seq: target.through_seq,
        };
        self.with_recent_chat(&cursor, |chat, kind| {
            let page =
                read::page(&self.inner.options.store, &chat.dir, kind, &cursor.chat_id, cursor.through_seq).map_err(|_| unavailable())?;
            project(target, &page)
        })
    }
}

fn project(target: pb::ReadRecentTurns, page: &pb::EventList) -> Result<pb::RecentTurns, EngineError> {
    if !recent_tools::valid_page(page, target.through_seq) {
        return Err(unavailable());
    }
    let mut turns = Vec::new();
    let mut seen = HashSet::new();
    let mut open = None;
    let mut last_ms = target.chat_created_ms;
    for event in &page.events {
        let completion = match &event.body {
            Some(EventBody::TurnStarted(_)) => None,
            Some(EventBody::TurnCompleted(done)) => Some(done),
            _ => continue,
        };
        let id = event.turn_id.as_str();
        if !recent_tools::valid_event_id(id) || event.ts_ms < last_ms {
            return Err(unavailable());
        }
        last_ms = event.ts_ms;
        let Some(done) = completion else {
            if open.is_some() || !seen.insert(id) {
                return Err(unavailable());
            }
            open = Some(event);
            continue;
        };
        if !matches!(
            done.status(),
            pb::TurnStatus::Completed | pb::TurnStatus::Failed | pb::TurnStatus::Interrupted | pb::TurnStatus::MaxTurns
        ) {
            return Err(unavailable());
        }
        let Some(start) = open.take() else {
            // Only the first boundary may close a turn started before this page.
            if page.first_seq == 1 || !seen.is_empty() {
                return Err(unavailable());
            }
            seen.insert(id);
            continue;
        };
        if start.turn_id != event.turn_id {
            return Err(unavailable());
        }
        let mut outcome = None;
        observe_outcome(&mut outcome, event, event.seq);
        turns.push(pb::RecordedTurn {
            started_seq: start.seq,
            started_ms: start.ts_ms,
            outcome,
        });
    }
    Ok(pb::RecentTurns {
        target: Some(target),
        first_seq: page.first_seq,
        turns,
    })
}

#[cfg(test)]
mod tests {
    use super::super::world::engine_world::{EngineWorld, PATIENCE};
    use super::super::{Source, new_id, notes};
    use super::*;
    use bastion_core::limits::{EVENT_TEXT_MAX_BYTES, READ_EVENTS_MAX_BYTES};
    use bastion_protocol::pb::{TurnStatus, command::Body, command_result::Result as Outcome};

    type TestResult = Result<(), Box<dyn std::error::Error>>;

    fn start(seq: u64, id: &str) -> pb::AgentEvent {
        pb::AgentEvent {
            seq,
            ts_ms: seq + 10,
            turn_id: id.into(),
            raw_ref: Some(pb::RecordRef { segment: 1, offset: seq }),
            body: Some(EventBody::TurnStarted(pb::TurnStarted {
                prompt_id: "private".into(),
            })),
            ..Default::default()
        }
    }

    fn end(seq: u64, id: &str, status: TurnStatus, duration_ms: Option<u64>) -> pb::AgentEvent {
        pb::AgentEvent {
            body: Some(EventBody::TurnCompleted(pb::TurnCompleted {
                status: status as i32,
                duration_ms,
                error_message: "private failure".into(),
                ..Default::default()
            })),
            ..start(seq, id)
        }
    }

    #[test]
    fn e4336_only_paired_boundaries_keep_reported_and_elapsed_times_distinct() -> TestResult {
        let target = pb::ReadRecentTurns {
            chat_created_ms: 10,
            through_seq: 14,
            ..Default::default()
        };
        let usage = |seq, id| pb::AgentEvent {
            body: Some(EventBody::UsageUpdated(pb::UsageUpdated::default())),
            ..start(seq, id)
        };
        let mut page = pb::EventList {
            first_seq: 3,
            events: vec![
                usage(3, "cut"),
                end(4, "cut", TurnStatus::Completed, None),
                start(5, "a"),
                usage(6, "a"),
                end(7, "a", TurnStatus::Completed, Some(0)),
                start(8, "b"),
                end(9, "b", TurnStatus::Failed, None),
                start(10, "c"),
                end(11, "c", TurnStatus::Interrupted, Some(50)),
                start(12, "d"),
                end(13, "d", TurnStatus::MaxTurns, Some(1)),
                start(14, "open"),
            ],
        };
        page.events[5].ts_ms = 17;
        let result = project(target.clone(), &page)?;
        assert_eq!(result.target, Some(target));
        assert_eq!(result.first_seq, 3);
        let turn = |started_seq, started_ms, seq, status: TurnStatus, duration_ms| pb::RecordedTurn {
            started_seq,
            started_ms,
            outcome: Some(pb::ChatTurnOutcome {
                seq,
                completed_ms: seq + 10,
                status: status as i32,
                duration_ms,
            }),
        };
        assert_eq!(
            result.turns,
            [
                turn(5, 15, 7, TurnStatus::Completed, Some(0)),
                turn(8, 17, 9, TurnStatus::Failed, None),
                turn(10, 20, 11, TurnStatus::Interrupted, Some(50)),
                turn(12, 22, 13, TurnStatus::MaxTurns, Some(1)),
            ]
        );
        Ok(())
    }

    #[test]
    fn e4336_rejects_the_whole_page_for_bad_storage_identity_order_status_or_time() {
        let target = pb::ReadRecentTurns {
            chat_created_ms: 11,
            through_seq: 4,
            ..Default::default()
        };
        let done = |seq, id| end(seq, id, TurnStatus::Completed, None);
        let page = pb::EventList {
            first_seq: 1,
            events: vec![start(1, "a"), done(2, "a"), start(3, "b"), done(4, "b")],
        };
        assert!(project(target.clone(), &page).is_ok());
        for case in 0..18 {
            let mut bad = page.clone();
            let events = &mut bad.events;
            match case {
                0 => bad.first_seq = 0,
                1 => events[1].seq = 3,
                2 => events[3].raw_ref = None,
                3 => events[2].body = None,
                4 => events[3].turn_id = "other".into(),
                5 | 6 => {
                    let id = if case == 5 { "" } else { "unsafe\u{202e}" };
                    events[2] = start(3, id);
                    events[3] = done(4, id);
                }
                7 => {
                    events[0] = done(1, "first");
                    events[1].body = Some(EventBody::UsageUpdated(pb::UsageUpdated::default()));
                }
                8 => events[3] = start(4, "overlap"),
                9 => events[2] = done(3, "again"),
                10 => {
                    events[2] = start(3, "a");
                    events[3] = done(4, "a");
                }
                11 => events[0].ts_ms = 10,
                12 => events[2].ts_ms = 11,
                13 => events[3].ts_ms = 12,
                14 => events[3] = end(4, "b", TurnStatus::Unspecified, None),
                15 => {
                    events[3].body = Some(EventBody::TurnCompleted(pb::TurnCompleted {
                        status: i32::MAX,
                        ..Default::default()
                    }));
                }
                16 => {
                    bad.first_seq = 2;
                    events.remove(0);
                    events[1] = done(3, "second");
                }
                _ => {
                    bad.first_seq = 2;
                    events.remove(0);
                    events[1] = start(3, "a");
                    events[2] = done(4, "a");
                }
            }
            assert_eq!(project(target.clone(), &bad), Err(unavailable()), "case {case}");
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4336_disjoint_reads_do_not_share_replay_watch_or_mutate_the_chat() -> TestResult {
        let world = EngineWorld::new("exit 1").await;
        let folder = world.main("turns");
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
        // Wait for the engine's own push watcher before counting subscriptions.
        tokio::time::timeout(PATIENCE, async {
            while chat.events.receiver_count() == 0 {
                tokio::task::yield_now().await;
            }
        })
        .await?;
        let watchers = chat.events.receiver_count();
        let mut state = chat.state.lock().await;
        let notice = notes::notice(pb::NoticeLevel::Info, &"z".repeat(EVENT_TEXT_MAX_BYTES));
        for _ in 0..=READ_EVENTS_MAX_BYTES / EVENT_TEXT_MAX_BYTES {
            world.engine.record(&chat, &mut state, Source::Engine, &notice)?;
        }
        let prompt = pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text("private question".into())),
        };
        let note = notes::turn(&new_id(), &new_id(), &[prompt]);
        world.engine.record(&chat, &mut state, Source::Engine, &note)?;
        let turn = state.turn.as_ref().ok_or("missing turn")?;
        let (started_seq, started_ms) = (turn.first_seq, turn.started_ms);
        let result = br#"{"type":"result","subtype":"error_during_execution","duration_ms":0,"errors":["private failure"]}"#;
        world.engine.record(&chat, &mut state, Source::Agent, result)?;
        let live = state.chat();
        let target = pb::ReadRecentTurns {
            workspace_id: row.workspace_id,
            chat_id: row.chat_id,
            chat_created_ms: row.created_ms,
            through_seq: live.last_seq,
        };
        let earlier = pb::ReadRecentTurns {
            through_seq: 1,
            ..target.clone()
        };
        let saved = || world.engine.store(|s| s.chat(&target.chat_id));
        let before = saved()?;
        let command = new_id();
        // Hold the first identity check until both requests enter dispatch.
        let (first, last, ()) = tokio::join!(
            world.run_with(&command, Body::ReadRecentTurns(earlier.clone())),
            world.run_with(&command, Body::ReadRecentTurns(target.clone())),
            async {
                tokio::task::yield_now().await;
                drop(state);
            }
        );
        let (Ok(Outcome::RecentTurns(empty)), Ok(Outcome::RecentTurns(recent))) = (first, last) else {
            return Err("recorded turn read failed".into());
        };
        assert_eq!(empty.target, Some(earlier));
        assert_eq!(empty.first_seq, 1);
        assert!(empty.turns.is_empty());
        assert_eq!(recent.target.as_ref(), Some(&target));
        assert!(recent.first_seq > 1 && recent.first_seq <= started_seq);
        let outcome = live.last_turn.ok_or("missing recorded outcome")?;
        assert_eq!(outcome.status(), TurnStatus::Failed);
        assert_eq!(outcome.duration_ms, Some(0));
        assert_eq!(
            recent.turns,
            [pb::RecordedTurn {
                started_seq,
                started_ms,
                outcome: Some(outcome)
            }]
        );
        assert_eq!(chat.events.receiver_count(), watchers);
        assert_eq!(chat.state.lock().await.chat(), live);
        assert_eq!(saved()?, before);
        assert!(world.engine.store(|s| s.stored_result(&command, 0, 0))?.is_none());

        for stale in [
            pb::ReadRecentTurns {
                chat_created_ms: row.created_ms + 1,
                ..target.clone()
            },
            pb::ReadRecentTurns {
                through_seq: live.last_seq + 1,
                ..target.clone()
            },
            pb::ReadRecentTurns {
                workspace_id: new_id(),
                ..target.clone()
            },
        ] {
            assert!(world.run_with(&command, Body::ReadRecentTurns(stale)).await.is_err());
        }
        world.set_state(&target.workspace_id, pb::WorkspaceState::Archived);
        assert!(world.run_with(&command, Body::ReadRecentTurns(target.clone())).await.is_err());
        world.set_state(&target.workspace_id, pb::WorkspaceState::Ready);
        let mut replaced = before.ok_or("missing stored chat")?;
        replaced.cuts += 1;
        world.engine.store(|s| s.update_chat(&replaced))?;
        assert!(world.run_with(&command, Body::ReadRecentTurns(target)).await.is_err());
        world.registry.shutdown().await;
        Ok(())
    }
}
