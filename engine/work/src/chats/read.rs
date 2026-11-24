//! Card E37. Reading a chat from its journal: the stored events are derived
//! again, from a turn on (CONTRACTS-3.md section 9 rule 1). `read_events`,
//! the subscribe of a `session:` stream (section 11) and the usage rows
//! (section 9 rules 3 and 4) are built on the one helper `read_stored`.
//!
//! Card E1402 (CONTRACTS-14.md): the agent of a chat changes in the middle,
//! so a read begins with the agent and the kind of its stretch (3.3 rule
//! 2), the usage rows take the agent, the kind and the account of each turn
//! (3.5), and the handoff of 4.1 is read here from the stored events.

use std::collections::{HashMap, VecDeque};
use std::path::Path;

use pitwall_agent::claude::decode::CUT_INPUT;
use pitwall_agent::decode::{AgentKind, ChatDecoder};
use pitwall_agent::handoff::{Handoff, HandoffInput, HandoffWriter};
use pitwall_agent::notes::AgentNote;
use pitwall_agent::usage::{FoldContext, fold};
use pitwall_agent::{RecordRef, Source, journal, notes};
use pitwall_core::limits::{READ_EVENTS_MAX_BYTES, SESSION_REPLAY_TURNS, SESSION_RESET_MAX_BYTES};
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::prompt_block::Block;
use pitwall_store::chats::TurnAgent;
use pitwall_store::{ChatRow, ChatTurnRow, SharedStore, Store};
use pitwall_term::registry::SessionSubscription;
use prost::Message;
use serde_json::Value;
use tokio::sync::mpsc;

use super::{State, journal_error, kind_of_pb, read_kind};
use crate::engine::Engine;

/// How many replayed events wait for a subscriber that reads slowly. The
/// reader of the journal waits behind them.
const REPLAY_QUEUE: usize = 64;

/// The agent of a stretch of a journal and its kind (CONTRACTS-14.md 3.3).
pub(super) type Stretch = (String, AgentKind);

/// The place of the first record of a journal.
const START: RecordRef = RecordRef { segment: 1, offset: 0 };

/// Where a read starts: the start of a turn, or the start of the journal.
pub(super) struct Origin {
    pub decoder: ChatDecoder,
    pub at: RecordRef,
    /// The number before the first event.
    pub seq: u64,
}

impl Origin {
    /// The start of the journal, with a new decoder of `kind` whose agent
    /// is not known: for the first turn of a nested chat, which keeps its
    /// agent (CONTRACTS-14.md 12).
    pub fn start(kind: AgentKind) -> Origin {
        Origin::first(&(String::new(), kind))
    }

    /// The start of the journal, with a new decoder of the first stretch
    /// (3.3 rule 2).
    pub fn first(first: &Stretch) -> Origin {
        Origin {
            decoder: ChatDecoder::new(&first.0, first.1),
            at: START,
            seq: 0,
        }
    }

    /// The start of a turn, with the decoder of its row, of the agent and
    /// the kind of that row (`agent`; an empty one reads as the first
    /// stretch). `None`: the start of the journal.
    pub fn of(first: &Stretch, turn: Option<&ChatTurnRow>, agent: Option<&TurnAgent>) -> Result<Origin, EngineError> {
        let Some(turn) = turn else {
            return Ok(Origin::first(first));
        };
        let (agent, kind) = stretch_of(first, agent);
        Ok(Origin {
            decoder: ChatDecoder::from_state(&agent, kind, &turn.decoder_state)
                .map_err(|error| EngineError::internal("the state of a turn", error))?,
            at: RecordRef {
                segment: turn.segment,
                offset: turn.offset,
            },
            seq: turn.first_seq.saturating_sub(1),
        })
    }
}

/// The agent and the kind of a row of `chat_turn`: an empty agent reads as
/// the first agent, an empty kind as the kind of the first stretch
/// (CONTRACTS-14.md section 1).
pub(super) fn stretch_of(first: &Stretch, agent: Option<&TurnAgent>) -> Stretch {
    let name = agent.map(|row| row.agent.as_str()).filter(|name| !name.is_empty());
    let kind = agent.and_then(|row| row.kind).and_then(kind_of_pb);
    (name.unwrap_or(&first.0).to_string(), kind.unwrap_or(first.1))
}

/// The agent and the kind of the turn `turn_id` of a chat, from its row.
pub(super) fn turn_agent(store: &Store, chat_id: &str, turn_id: &str) -> Result<Option<TurnAgent>, EngineError> {
    Ok(store.turn_agents(chat_id)?.into_iter().find(|row| row.turn_id == turn_id))
}

/// Calls `each` with every note of the engine (the records of the source
/// 3) from `from` on, with its place, until it returns false.
pub(super) fn scan_notes(dir: &Path, from: RecordRef, mut each: impl FnMut(RecordRef, &Value) -> bool) -> Result<(), EngineError> {
    for record in journal::read(dir, from).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        if record.source != Source::Engine {
            continue;
        }
        let Ok(note) = serde_json::from_slice::<Value>(&record.payload) else {
            continue;
        };
        if !each(record.at, &note) {
            break;
        }
    }
    Ok(())
}

/// Every note `agent` of a journal, with its place, in their order.
pub(super) fn agent_notes(dir: &Path) -> Result<Vec<(RecordRef, AgentNote)>, EngineError> {
    let mut found = Vec::new();
    scan_notes(dir, START, |at, note| {
        if let Some(agent) = notes::agent_of(note) {
            found.push((at, agent));
        }
        true
    })?;
    Ok(found)
}

/// True for a turn whose line can carry a handoff (CONTRACTS-14.md 4.4
/// rule 4): its first text block, after spaces, does not start with `/`.
pub(super) fn takes_handoff(blocks: &[pb::PromptBlock]) -> bool {
    let first = blocks.iter().find_map(|block| match &block.block {
        Some(Block::Text(text)) => Some(text.as_str()),
        _ => None,
    });
    !first.is_some_and(|text| text.trim_start().starts_with('/'))
}

/// The newest note `agent` of a journal with its place, and whether a
/// turn after it took its handoff (4.4 rule 2: a `turn` note whose line
/// can carry one). `None`: the chat never changed its agent.
pub(super) fn newest_agent_note(dir: &Path) -> Result<Option<(RecordRef, AgentNote, bool)>, EngineError> {
    let mut newest: Option<(RecordRef, AgentNote, bool)> = None;
    scan_notes(dir, START, |at, note| {
        if let Some(agent) = notes::agent_of(note) {
            newest = Some((at, agent, false));
        } else if note["pitwall"].as_str() == Some("turn")
            && let Some((_, _, used)) = newest.as_mut()
        {
            *used |= takes_handoff(&notes::blocks_of(&note["blocks"]));
        }
        true
    })?;
    Ok(newest)
}

/// The agent and the kind of the first stretch of a chat (CONTRACTS-14.md
/// 3.3 rule 2): `first_agent` (empty: the agent of the chat, a chat that a
/// move brought in before its open), and its kind: the kind of a row of
/// `chat_turn` of that agent (an entry keeps its kind), else the
/// `from_kind` of the first note `agent` of the journal, else the kind of
/// the entry in the registry (a gone one reads as `claude`, as in part 3).
pub(super) fn first_stretch(store: &Store, dir: &Path, chat: &ChatRow, first_agent: &str) -> Result<Stretch, EngineError> {
    let first = match first_agent {
        "" => chat.agent.clone(),
        named => named.to_string(),
    };
    let stamped = store
        .turn_agents(&chat.chat_id)?
        .into_iter()
        .filter(|row| row.agent == first || row.agent.is_empty())
        .find_map(|row| row.kind.and_then(kind_of_pb));
    if let Some(kind) = stamped {
        return Ok((first, kind));
    }
    let mut noted = None;
    scan_notes(dir, START, |_, note| match notes::agent_of(note) {
        Some(agent) => {
            noted = Some(agent.from_kind);
            false
        }
        None => true,
    })?;
    if let Some(kind) = noted.as_deref().and_then(AgentKind::from_name) {
        return Ok((first, kind));
    }
    let kind = read_kind(store, &first)?;
    Ok((first, kind))
}

/// Reads the stored events of a journal from `origin` on, numbered, up to
/// the number `last`. Transient events are dropped. `each` returns false to
/// end the read. The answer is the number of the last event that was read.
pub(super) fn read_stored(
    dir: &Path,
    mut origin: Origin,
    last: u64,
    mut each: impl FnMut(pb::AgentEvent) -> bool,
) -> Result<u64, EngineError> {
    let mut seq = origin.seq;
    if seq >= last {
        return Ok(seq);
    }
    for record in journal::read(dir, origin.at).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        let events = origin.decoder.push(record.source, record.ts_ms, &record.payload, Some(record.at));
        for mut event in events.into_iter().filter(|event| event.raw_ref.is_some()) {
            seq += 1;
            event.seq = seq;
            if !each(event) || seq >= last {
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
fn page(store: &SharedStore, dir: &Path, stretch: &Stretch, chat_id: &str, end: u64) -> Result<pb::EventList, EngineError> {
    let mut window: VecDeque<pb::AgentEvent> = VecDeque::new();
    let mut size = 0;
    let mut upto = end;
    loop {
        let (turn, agent) = {
            let store = store
                .lock()
                .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
            let turn = store.chat_turn_of_seq(chat_id, upto)?;
            let agent = match &turn {
                Some(turn) => turn_agent(&store, chat_id, &turn.turn_id)?,
                None => None,
            };
            (turn, agent)
        };
        let first = turn.as_ref().map_or(1, |turn| turn.first_seq);
        // The events of this turn up to `upto`: of those, the end that fits.
        let mut chunk: VecDeque<pb::AgentEvent> = VecDeque::new();
        let mut full = false;
        let read = read_stored(dir, Origin::of(stretch, turn.as_ref(), agent.as_ref())?, upto, |event| {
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
                && text.len() > each
            {
                let mut end = each;
                while !text.is_char_boundary(end) {
                    end -= 1;
                }
                text.truncate(end);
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
    pub native_type: String,
    pub segment: u32,
    pub offset: u64,
    pub payload: Vec<u8>,
}

/// The records of the `raw` events of a chat, read from its journal. For
/// `pitwall chat raw`: that is how a new frame kind is found.
pub fn raw_records(paths: &Paths, chat_id: &str) -> Result<Vec<RawRecord>, EngineError> {
    let dir = paths.chat(chat_id);
    // The decoder of the first stretch (CONTRACTS-14.md 3.3 rule 2): the
    // store of the root and the journal say it.
    let store = Store::open_read_only(&paths.store())?;
    let chat = store
        .chat(chat_id)?
        .ok_or_else(|| EngineError::not_found(format!("no chat {chat_id}")))?;
    let first = first_stretch(&store, &dir, &chat, &store.chat_agents(chat_id)?.first_agent)?;
    let mut found = Vec::new();
    read_stored(&dir, Origin::first(&first), u64::MAX, |event| {
        if let (Some(EventBody::Raw(raw)), Some(at)) = (&event.body, &event.raw_ref) {
            found.push((event.seq, raw.native_type.clone(), RecordRef::from(*at)));
        }
        true
    })?;
    found
        .into_iter()
        .map(|(seq, native_type, at)| {
            Ok(RawRecord {
                seq,
                native_type,
                segment: at.segment,
                offset: at.offset,
                payload: record_at(&dir, at)?.payload,
            })
        })
        .collect()
}

/// Removes the usage rows of a chat and folds its journal again (section 9
/// rule 4). The rows are those that the engine writes at each turn end: the
/// fold runs for each turn, so no more than one turn is in memory. Each turn
/// is folded with its own agent and kind (its row of `chat_turn`; a turn
/// that started by itself, the stretch it is in) and the account of the
/// newest note `process` before it (CONTRACTS-14.md 3.5). Returns the count
/// of events that were read.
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
    let dir = paths.chat(chat_id);
    let first = first_stretch(store, &dir, &chat, &store.chat_agents(chat_id)?.first_agent)?;
    let rows: HashMap<String, TurnAgent> = store
        .turn_agents(chat_id)?
        .into_iter()
        .map(|row| (row.turn_id.clone(), row))
        .collect();
    let mut context = FoldContext {
        chat_id: chat.chat_id.clone(),
        organization_id: project.organization_id,
        workspace_id: chat.workspace_id,
        agent: first.0.clone(),
        kind: first.1,
        agent_version: String::new(),
        account: chat.account.clone(),
    };
    store.delete_usage_of_chat(chat_id)?;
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
    let mut decoder = ChatDecoder::new(&first.0, first.1);
    let (mut seq, mut turn) = (0, Vec::new());
    // The account of the newest note `process` (CONTRACTS-3.md section 4).
    let mut account = chat.account;
    for record in journal::read(&dir, START).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        if record.source == Source::Engine
            && let Ok(note) = serde_json::from_slice::<Value>(&record.payload)
            && note["pitwall"].as_str() == Some("process")
            && let Some(by) = note["account"].as_str()
        {
            account = by.to_string();
        }
        let stretch = (decoder.agent().to_string(), decoder.kind());
        for mut event in decoder
            .push(record.source, record.ts_ms, &record.payload, Some(record.at))
            .into_iter()
            .filter(|event| event.raw_ref.is_some())
        {
            seq += 1;
            event.seq = seq;
            if matches!(event.body, Some(EventBody::TurnStarted(_))) {
                let (agent, kind) = stretch_of(&stretch, rows.get(&event.turn_id));
                context.agent = agent;
                context.kind = kind;
                context.account = account.clone();
            }
            let ends = matches!(event.body, Some(EventBody::TurnCompleted(_)));
            turn.push(event);
            if ends {
                write(&mut turn, &mut context)?;
            }
        }
    }
    write(&mut turn, &mut context)?;
    Ok(seq)
}

/// The range of a handoff (CONTRACTS-14.md 4.1) and what its writer needs
/// besides the events (4.2).
pub(super) struct HandoffRange {
    /// The row of `chat_turn` of the turn after which the range starts, with
    /// its agent and kind; `None`: from the start of the journal.
    pub from: Option<(ChatTurnRow, Stretch)>,
    /// That turn: its events and the ones before are left out. Empty: every
    /// turn of the chat.
    pub after: String,
    /// The read ends right before this record (the note `agent` of the
    /// handoff, for its prompt, 4.4 rule 2). `None`: at the end.
    pub until: Option<RecordRef>,
    /// `returning` and `file` of the writer; `names` maps each `turn_id`
    /// of `chat_turn` to the name of its agent.
    pub input: HandoffInput,
    /// The name of each agent of the chat, by its ID.
    pub agent_names: HashMap<String, String>,
}

/// Reads the stored events of a handoff's range and pushes them one by one
/// into its writer (4.1): the events of a chat are never all in memory.
/// The first turn of the range and its agent are known when its first event
/// comes. No event in the range: an empty handoff with 0 turns.
pub(super) fn handoff_of(dir: &Path, first: &Stretch, range: HandoffRange) -> Result<Handoff, EngineError> {
    let HandoffRange {
        from,
        after,
        until,
        input,
        agent_names,
    } = range;
    let (mut decoder, start, mut turns) = match from {
        Some((row, (agent, kind))) => (
            ChatDecoder::from_state(&agent, kind, &row.decoder_state)
                .map_err(|error| EngineError::internal("the state of a turn", error))?,
            RecordRef {
                segment: row.segment,
                offset: row.offset,
            },
            row.turn_no.saturating_sub(1),
        ),
        None => (ChatDecoder::new(&first.0, first.1), START, 0),
    };
    let name_of = |agent: &str| agent_names.get(agent).cloned().unwrap_or_else(|| agent.to_string());
    let (mut skipping, mut seen) = (!after.is_empty(), false);
    let mut writer: Option<HandoffWriter> = None;
    for record in journal::read(dir, start).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        if until == Some(record.at) {
            break;
        }
        for event in decoder
            .push(record.source, record.ts_ms, &record.payload, Some(record.at))
            .into_iter()
            .filter(|event| event.raw_ref.is_some())
        {
            let started = matches!(event.body, Some(EventBody::TurnStarted(_)));
            if skipping {
                // The turn that the agent saw last, and what came before it.
                let other = started && seen && event.turn_id != after;
                if !other {
                    if event.turn_id == after {
                        seen = true;
                        skipping = !matches!(event.body, Some(EventBody::TurnCompleted(_)));
                    }
                    if started {
                        turns += 1;
                    }
                    continue;
                }
                skipping = false;
            }
            let writer = writer.get_or_insert_with(|| {
                HandoffWriter::new(HandoffInput {
                    first_turn_no: turns + 1,
                    first_name: name_of(decoder.agent()),
                    ..input.clone()
                })
            });
            writer.push(&event);
            if started {
                turns += 1;
            }
        }
    }
    Ok(writer.map(HandoffWriter::finish).unwrap_or_default())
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
            Some(position) if position.epoch != self.epoch() => Some(pb::ResetReason::NewEpoch),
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
        let (last_seq, first) = {
            let st = chat.state.lock().await;
            (st.row.last_seq, st.first.clone())
        };
        if read.before_seq < 2 || read.before_seq > last_seq + 1 {
            return Err(EngineError::invalid(format!(
                "before_seq is 2 to {}: the chat has {last_seq} events",
                last_seq + 1
            )));
        }
        let (store, dir) = (self.inner.options.store.clone(), chat.dir.clone());
        tokio::task::spawn_blocking(move || page(&store, &dir, &first, &read.chat_id, read.before_seq - 1))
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
        let agent = match &resume.from {
            Some(turn) => self.store(|s| Ok(turn_agent(s, chat_id, &turn.turn_id)))??,
            None => None,
        };
        let origin = Origin::of(&st.first, resume.from.as_ref(), agent.as_ref())?;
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
            epoch: st.epoch(),
            reset,
            replay,
            open: st.open_events(),
            events: chat.events.subscribe(),
        })
    }
}
