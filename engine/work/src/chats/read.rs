//! Card E37. Reading a chat from its journal: the stored events are derived
//! again, from a turn on (CONTRACTS-3.md section 9 rule 1). `read_events`,
//! the subscribe of a `session:` stream (section 11) and the usage rows
//! (section 9 rules 3 and 4) are built on the one helper `read_stored`.

use std::collections::VecDeque;
use std::path::Path;

use bastion_agent::claude::decode::CUT_INPUT;
use bastion_agent::decode::{AgentKind, AnyDecoder};
use bastion_agent::usage::{FoldContext, fold};
use bastion_agent::{RecordRef, journal, notes};
use bastion_core::limits::{READ_EVENTS_MAX_BYTES, SESSION_REPLAY_TURNS, SESSION_RESET_MAX_BYTES};
use bastion_core::{EngineError, Paths};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body as EventBody;
use bastion_protocol::pb::prompt_block::Block;
use bastion_store::{ChatTurnRow, SharedStore, Store};
use bastion_term::registry::SessionSubscription;
use prost::Message;
use serde_json::Value;
use tokio::sync::mpsc;

use super::{State, epoch_of_kind, journal_error, read_kind};
use crate::engine::Engine;

/// How many replayed events wait for a subscriber that reads slowly. The
/// reader of the journal waits behind them.
const REPLAY_QUEUE: usize = 64;

/// Where a read starts: the start of a turn, or the start of the journal.
pub(super) struct Origin {
    pub decoder: AnyDecoder,
    pub at: RecordRef,
    /// The number before the first event.
    pub seq: u64,
}

impl Origin {
    /// The start of the journal, with a new decoder of the kind of the chat.
    pub fn start(kind: AgentKind) -> Origin {
        Origin {
            decoder: AnyDecoder::new(kind),
            at: RecordRef { segment: 1, offset: 0 },
            seq: 0,
        }
    }

    /// The start of a turn, with the decoder of its row. `None`: the start
    /// of the journal.
    pub fn of(kind: AgentKind, turn: Option<&ChatTurnRow>) -> Result<Origin, EngineError> {
        let Some(turn) = turn else {
            return Ok(Origin::start(kind));
        };
        Ok(Origin {
            decoder: AnyDecoder::from_state(kind, &turn.decoder_state)
                .map_err(|error| EngineError::internal("the state of a turn", error))?,
            at: RecordRef {
                segment: turn.segment,
                offset: turn.offset,
            },
            seq: turn.first_seq.saturating_sub(1),
        })
    }
}

/// Reads the stored events of a journal from `origin` on, numbered, up to
/// the number `last`. Transient events are dropped. `each` returns false to
/// end the read. The answer is the number of the last event that was read.
pub(super) fn read_stored(dir: &Path, origin: Origin, last: u64, mut each: impl FnMut(pb::AgentEvent) -> bool) -> Result<u64, EngineError> {
    read_stored_with_frames(dir, origin, last, |event, _| each(event))
}

/// A turn preview also needs the parent of an assistant frame. Claude's
/// decoder retains that field only for tool calls.
pub(super) fn read_stored_with_frames(
    dir: &Path,
    mut origin: Origin,
    last: u64,
    mut each: impl FnMut(pb::AgentEvent, Option<&Value>) -> bool,
) -> Result<u64, EngineError> {
    let mut seq = origin.seq;
    if seq >= last {
        return Ok(seq);
    }
    for record in journal::read(dir, origin.at).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        let frame = bastion_agent::decode::parse(&record.payload);
        let events = origin
            .decoder
            .push_parsed(record.source, record.ts_ms, frame.as_ref(), Some(record.at));
        for mut event in events.into_iter().filter(|event| event.raw_ref.is_some()) {
            seq += 1;
            event.seq = seq;
            if !each(event, frame.as_ref()) || seq >= last {
                return Ok(seq);
            }
        }
    }
    Ok(seq)
}

/// The record at a place of a journal.
fn record_at(dir: &Path, at: RecordRef) -> Result<journal::Record, EngineError> {
    journal::read(dir, at)
        .map_err(journal_error)?
        .next()
        .ok_or_else(|| EngineError::internal("the journal of the chat", "it has no record at a place that the store holds"))?
        .map_err(journal_error)
}

/// The note of the engine at a place.
pub(super) fn note_at(dir: &Path, at: RecordRef) -> Result<Value, EngineError> {
    serde_json::from_slice(&record_at(dir, at)?.payload).map_err(|error| EngineError::internal("a note of the journal", error))
}

/// The blocks of the `prompt` note or the `turn` note at a place.
pub(super) fn blocks_at(dir: &Path, at: RecordRef) -> Result<Vec<pb::PromptBlock>, EngineError> {
    Ok(notes::blocks_of(&note_at(dir, at)?["blocks"]))
}

/// The size of one event in an encoded `EventList`.
fn listed_len(event: &pb::AgentEvent) -> usize {
    let len = event.encoded_len();
    1 + prost::encoding::encoded_len_varint(len as u64) + len
}

/// One answer of `read_events`: the stored events that end at `end`, as
/// many as fit in `READ_EVENTS_MAX_BYTES`, and at least one.
// ponytail: a page inside a very long turn reads that turn from its start
// each time. An index of places inside a turn when a chat shows it.
pub(super) fn page(store: &SharedStore, dir: &Path, kind: AgentKind, chat_id: &str, end: u64) -> Result<pb::EventList, EngineError> {
    page_with_frames(store, dir, kind, chat_id, end, |_, _| {})
}

/// Turns are visited newest first. An observed event can fall outside the
/// final page, so check the returned sequence range before using it.
pub(super) fn page_with_frames(
    store: &SharedStore,
    dir: &Path,
    kind: AgentKind,
    chat_id: &str,
    end: u64,
    mut observe: impl FnMut(&pb::AgentEvent, Option<&Value>),
) -> Result<pb::EventList, EngineError> {
    let mut window: VecDeque<pb::AgentEvent> = VecDeque::new();
    let mut size = 0;
    let mut upto = end;
    loop {
        let turn = store
            .lock()
            .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?
            .chat_turn_of_seq(chat_id, upto)?;
        let first = turn.as_ref().map_or(1, |turn| turn.first_seq);
        // The events of this turn up to `upto`: of those, the end that fits.
        let mut chunk: VecDeque<pb::AgentEvent> = VecDeque::new();
        let mut full = false;
        let read = read_stored_with_frames(dir, Origin::of(kind, turn.as_ref())?, upto, |event, frame| {
            observe(&event, frame);
            size += listed_len(&event);
            chunk.push_back(event);
            while size > READ_EVENTS_MAX_BYTES && chunk.len() + window.len() > 1 {
                let Some(dropped) = chunk.pop_front() else { break };
                size -= listed_len(&dropped);
                full = true;
            }
            true
        })?;
        if read != upto {
            return Err(EngineError::internal(
                "the journal of the chat",
                format!("it holds {read} events where the chat counted {upto}"),
            ));
        }
        // An older turn that does not fit at all leaves the answer as it was.
        full |= size > READ_EVENTS_MAX_BYTES;
        while let Some(event) = chunk.pop_back() {
            window.push_front(event);
        }
        if full || first <= 1 {
            break;
        }
        upto = first - 1;
    }
    Ok(pb::EventList {
        first_seq: window.front().map_or(end + 1, |event| event.seq),
        events: window.into(),
    })
}

/// The state of a reset, at most `SESSION_RESET_MAX_BYTES` when encoded
/// (section 11.2 rule 2): a reset that fits in no message frame would
/// never reach the client. Nothing is left out. The inputs of the pending
/// approvals get half of the budget: the ones after it are sent with
/// `input_cut`. Then the previews of the queue share what is left: each
/// text is cut further, and `cut` says so.
fn reset_state(seq: u64, chat: pb::Chat, queue: Vec<pb::QueuedPrompt>, mut pending: Vec<pb::AgentEvent>) -> pb::SessionReset {
    let mut inputs = 0;
    for event in &mut pending {
        let Some(EventBody::ApprovalRequested(requested)) = &mut event.body else {
            continue;
        };
        inputs += requested.input_json.len();
        if inputs > SESSION_RESET_MAX_BYTES / 2 && !requested.input_cut {
            inputs -= requested.input_json.len();
            requested.input_json = CUT_INPUT.to_string();
            requested.input_cut = true;
        }
    }
    let mut reset = pb::SessionReset {
        seq,
        chat: Some(chat),
        queue,
        pending_approvals: pending,
    };
    let size = reset.encoded_len();
    if size <= SESSION_RESET_MAX_BYTES {
        return reset;
    }
    let texts = || {
        reset
            .queue
            .iter()
            .flat_map(|prompt| &prompt.blocks)
            .filter_map(|block| match &block.block {
                Some(Block::Text(text)) => Some(text.len()),
                _ => None,
            })
    };
    // What the reset takes with every text empty, or less: a shorter text
    // has no longer length field.
    let rest = size - texts().sum::<usize>();
    let each = SESSION_RESET_MAX_BYTES.saturating_sub(rest) / texts().count().max(1);
    for prompt in &mut reset.queue {
        for block in &mut prompt.blocks {
            if let Some(Block::Text(text)) = &mut block.block
                && bastion_core::text::shorten(text, each)
            {
                prompt.cut = true;
            }
        }
    }
    reset
}

/// A record that the decoder has no rule for: its `raw` event, and what
/// the journal holds there (section 5.9).
pub struct RawRecord {
    pub seq: u64,
    /// When the record was written (CONTRACTS-12.md section 6).
    pub ts_ms: u64,
    pub native_type: String,
    pub segment: u32,
    pub offset: u64,
    pub payload: Vec<u8>,
}

/// The records of the `raw` events of a chat, read from its journal. For
/// `bastion chat raw`: that is how a new frame kind is found.
pub fn raw_records(paths: &Paths, chat_id: &str) -> Result<Vec<RawRecord>, EngineError> {
    let dir = paths.chat(chat_id);
    // The decoder of the kind of the chat's agent: the store of the root says it.
    let store = Store::open_read_only(&paths.store())?;
    let chat = store
        .chat(chat_id)?
        .ok_or_else(|| EngineError::not_found(format!("no chat {chat_id}")))?;
    let mut found = Vec::new();
    read_stored(&dir, Origin::start(read_kind(&store, &chat.agent)?), u64::MAX, |event| {
        if let (Some(EventBody::Raw(raw)), Some(at)) = (&event.body, &event.raw_ref) {
            found.push((event.seq, raw.native_type.clone(), RecordRef::from(*at)));
        }
        true
    })?;
    found
        .into_iter()
        .map(|(seq, native_type, at)| {
            let record = record_at(&dir, at)?;
            Ok(RawRecord {
                seq,
                ts_ms: record.ts_ms,
                native_type,
                segment: at.segment,
                offset: at.offset,
                payload: record.payload,
            })
        })
        .collect()
}

/// `ms` as a local time with milliseconds, `YYYY-MM-DD HH:MM:SS.mmm`
/// (CONTRACTS-12.md section 6). `zone` is the TZif file of the local zone
/// (`/etc/localtime`); with none, or one that does not read, the time is
/// UTC and ends with `Z`.
pub fn local_time(ms: u64, zone: Option<&[u8]>) -> String {
    let utc_ms = i64::try_from(ms).unwrap_or(i64::MAX);
    let offset = zone.and_then(|zone| bastion_agent::claude::usage_text::utc_offset_seconds(zone, utc_ms));
    let local_ms = utc_ms.saturating_add(i64::from(offset.unwrap_or(0)) * 1_000);
    let (days, in_day) = (local_ms.div_euclid(86_400_000), local_ms.rem_euclid(86_400_000));
    let (year, month, day) = bastion_agent::claude::usage_text::civil_from_days(days);
    let (hour, minute, second, milli) = (in_day / 3_600_000, in_day / 60_000 % 60, in_day / 1_000 % 60, in_day % 1_000);
    let utc = if offset.is_none() { "Z" } else { "" };
    format!("{year:04}-{month:02}-{day:02} {hour:02}:{minute:02}:{second:02}.{milli:03}{utc}")
}

/// Removes the usage rows of a chat and folds its journal again (section 9
/// rule 4). The rows are those that the engine writes at each turn end: the
/// fold runs for each turn, so no more than one turn is in memory. Returns
/// the count of events that were read.
pub fn rebuild_usage(store: &Store, paths: &Paths, chat_id: &str) -> Result<u64, EngineError> {
    let chat = store
        .chat(chat_id)?
        .ok_or_else(|| EngineError::not_found(format!("no chat {chat_id}")))?;
    let workspace = store
        .workspace(&chat.workspace_id)?
        .ok_or_else(|| EngineError::not_found("the workspace of the chat is gone"))?;
    let project = store
        .project(&workspace.project_id)?
        .ok_or_else(|| EngineError::not_found("the project of the chat is gone"))?;
    let kind = read_kind(store, &chat.agent)?;
    let mut context = FoldContext {
        chat_id: chat.chat_id.clone(),
        organization_id: project.organization_id,
        workspace_id: chat.workspace_id,
        agent: chat.agent,
        kind,
        agent_version: String::new(),
        account: chat.account,
    };
    store.delete_usage_of_chat(chat_id)?;
    let mut turn: Vec<pb::AgentEvent> = Vec::new();
    let mut failed = None;
    let write = |turn: &mut Vec<pb::AgentEvent>, context: &mut FoldContext| {
        let written = store.insert_usage(&fold(context, turn));
        // The rows of the next turn have the version of the newest `init`.
        for event in turn.drain(..) {
            if let Some(EventBody::SessionStarted(started)) = event.body {
                context.agent_version = started.agent_version;
            }
        }
        written
    };
    let read = read_stored(&paths.chat(chat_id), Origin::start(kind), u64::MAX, |event| {
        let ends = matches!(event.body, Some(EventBody::TurnCompleted(_)));
        turn.push(event);
        if ends && let Err(error) = write(&mut turn, &mut context) {
            failed = Some(error);
        }
        failed.is_none()
    })?;
    if let Some(error) = failed {
        return Err(error.into());
    }
    write(&mut turn, &mut context)?;
    Ok(read)
}

impl State {
    /// What a subscriber gets first, by rule 2 or 3 of section 11.2: the
    /// reason of a reset (`None`: the client is current), and the turn at
    /// whose start the stored events of a reset begin.
    fn resume(&self, store: &Store, position: Option<&pb::Position>, lagged: bool) -> Result<Resume, EngineError> {
        let chat_id = &self.row.chat_id;
        let turn = |turn_no: u32| -> Result<Option<ChatTurnRow>, EngineError> { Ok(store.chat_turns(chat_id, turn_no, turn_no)?.pop()) };
        // The turn that is `SESSION_REPLAY_TURNS` turns before the newest.
        let far = match self.turn_no.checked_sub(SESSION_REPLAY_TURNS) {
            Some(turn_no) if turn_no >= 1 => turn(turn_no)?,
            _ => None,
        };
        let reason = match position {
            _ if lagged => Some(pb::ResetReason::TooFarBehind),
            None => Some(pb::ResetReason::First),
            Some(position) if position.epoch != epoch_of_kind(self.decoder.kind(), self.row.cuts) => Some(pb::ResetReason::NewEpoch),
            Some(position) if position.at > self.row.last_seq => Some(pb::ResetReason::Ahead),
            Some(position) if far.as_ref().is_some_and(|far| position.at < far.first_seq) => Some(pb::ResetReason::TooFarBehind),
            Some(_) => None,
        };
        let from = match (reason, position) {
            // A reset: from the turn that is `SESSION_REPLAY_TURNS - 1`
            // turns before the newest, or from the start.
            (Some(_), _) => match (self.turn_no + 1).checked_sub(SESSION_REPLAY_TURNS) {
                Some(turn_no) if turn_no >= 1 => turn(turn_no)?,
                _ => None,
            },
            // Current: from the turn that holds the first missing event.
            (None, Some(position)) => store.chat_turn_of_seq(chat_id, position.at + 1)?,
            (None, None) => None,
        };
        Ok(Resume { reason, from })
    }
}

struct Resume {
    reason: Option<pb::ResetReason>,
    from: Option<ChatTurnRow>,
}

impl Engine {
    pub(crate) async fn read_events(&self, read: pb::ReadEvents) -> Result<pb::EventList, EngineError> {
        let chat = self.chat(&read.chat_id)?;
        let (last_seq, kind) = {
            let st = chat.state.lock().await;
            (st.row.last_seq, st.decoder.kind())
        };
        if read.before_seq < 2 || read.before_seq > last_seq + 1 {
            return Err(EngineError::invalid(format!(
                "before_seq is 2 to {}: the chat has {last_seq} events",
                last_seq + 1
            )));
        }
        let (store, dir) = (self.inner.options.store.clone(), chat.dir.clone());
        tokio::task::spawn_blocking(move || page(&store, &dir, kind, &read.chat_id, read.before_seq - 1))
            .await
            .map_err(|error| EngineError::internal("reading the events of a chat", error))?
    }

    /// See `Upper::watch_session`. Everything is taken under the lock of
    /// the chat, so no event is lost or sent twice. The stored events are
    /// then read from the journal beside the chat.
    pub(crate) async fn watch_session(
        &self,
        chat_id: &str,
        position: Option<pb::Position>,
        lagged: bool,
    ) -> Result<SessionSubscription, EngineError> {
        let chat = self.chat(chat_id)?;
        let st = chat.state.lock().await;
        let resume = self.store(|s| Ok(st.resume(s, position.as_ref(), lagged)))??;
        let origin = Origin::of(st.decoder.kind(), resume.from.as_ref())?;
        // The subscriber holds every event up to this number.
        let held = match (resume.reason, &position) {
            (None, Some(position)) => position.at,
            _ => origin.seq,
        };
        let last = st.row.last_seq;
        let reset = resume.reason.map(|reason| {
            let state = reset_state(
                held,
                st.chat(),
                st.queue.iter().map(|queued| queued.preview.clone()).collect(),
                st.pending.iter().map(|pending| pending.event.clone()).collect(),
            );
            (reason, state)
        });
        let (stored, replay) = mpsc::channel(REPLAY_QUEUE);
        if held < last {
            let dir = chat.dir.clone();
            tokio::task::spawn_blocking(move || {
                let read = read_stored(&dir, origin, last, |event| {
                    event.seq <= held || stored.blocking_send(Ok(event)).is_ok()
                });
                let error = match read {
                    Ok(read) if read >= last || stored.is_closed() => return,
                    Ok(read) => EngineError::internal(
                        "the journal of the chat",
                        format!("it holds {read} events where the chat counted {last}"),
                    ),
                    Err(error) => error,
                };
                let _ = stored.blocking_send(Err(error));
            });
        }
        Ok(SessionSubscription {
            epoch: epoch_of_kind(st.decoder.kind(), st.row.cuts),
            reset,
            replay,
            open: st.open_events(),
            events: chat.events.subscribe(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e1201_a_record_time_is_local_with_milliseconds() {
        assert_eq!(local_time(1_795_372_987_607, None), "2026-11-22 18:43:07.607Z", "no zone: UTC");
        assert_eq!(local_time(5, Some(b"not tzif")), "1970-01-01 00:00:00.005Z");
        // The zone files of the system: Paris is UTC+1 in November, UTC+2 in July.
        let paris = std::fs::read("/usr/share/zoneinfo/Europe/Paris").expect("the zone file of Paris");
        assert_eq!(local_time(1_795_372_987_607, Some(&paris)), "2026-11-22 19:43:07.607");
        assert_eq!(local_time(1_782_864_000_005, Some(&paris)), "2026-07-01 02:00:00.005");
    }
}
