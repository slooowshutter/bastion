//! Card E37. What the engine does for each chat at its start
//! (CONTRACTS-3.md section 6.5), and the read-only look at a journal for
//! `pitwall doctor`.

use std::path::Path;

use pitwall_agent::claude::decode::DECODER_VERSION;
use pitwall_agent::journal::{self, Journal};
use pitwall_agent::{RecordRef, Source, notes};
use pitwall_core::limits::JOURNAL_RECORD_HEAD;
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_store::{ChatPromptRow, ChatRow, ChatTurnRow, SharedStore};
use serde_json::Value;

use super::read::{Origin, blocks_at, rebuild_usage};
use super::{Queued, State, journal_error, preview_of};
use crate::engine::{Engine, now_ms};

/// Numbers the stored events of one record, and keeps what the chat row and
/// the next process need of them.
fn count(events: Vec<pb::AgentEvent>, seq: &mut u64, row: &mut ChatRow, agent_version: &mut String) {
    for event in events.into_iter().filter(|event| event.raw_ref.is_some()) {
        *seq += 1;
        if let Some(EventBody::SessionStarted(started)) = event.body {
            row.native_session_id = started.native_session_id;
            *agent_version = started.agent_version;
        }
    }
}

/// The five steps of section 6.5 for one chat. Blocking: it reads the
/// journal from the newest turn to its end.
fn load(store: &SharedStore, paths: &Paths, mut row: ChatRow) -> Result<State, EngineError> {
    let store = store
        .lock()
        .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
    let chat_id = row.chat_id.clone();
    let dir = paths.chat(&chat_id);
    // 1. A journal that lost its end: a new epoch, and no row points past the end.
    let mut journal = Journal::open(&dir).map_err(journal_error)?;
    let cut = journal.cut_at_open() != 0;
    let mut rebuild = false;
    if cut {
        let end = journal.end();
        row.cuts += 1;
        store.delete_chat_turns_from(&chat_id, end.segment, end.offset)?;
        store.delete_chat_prompts_from(&chat_id, end.segment, end.offset)?;
        rebuild = true;
    }
    // 2. The rows of another decoder hold states that this one cannot read.
    // After a cut the journal is read from its start too: a `turn` note or
    // a `cancel` note can be in the lost end while the row of its prompt
    // has its state, and only the notes say what is true.
    let mut newest = store.newest_chat_turn(&chat_id)?;
    let origin = match newest.as_ref().filter(|turn| turn.decoder_version == DECODER_VERSION && !cut) {
        Some(turn) => Origin::of(Some(turn)).ok(),
        None => None,
    };
    let origin = match origin {
        Some(origin) => origin,
        None => {
            if newest.take().is_some() {
                store.delete_chat_turns(&chat_id)?;
                rebuild = true;
            }
            Origin::start()
        }
    };
    // 3. From the newest turn to the end.
    let known = newest.as_ref().map(|turn| RecordRef {
        segment: turn.segment,
        offset: turn.offset,
    });
    let mut turn_no = newest.map_or(0, |turn| turn.turn_no);
    let (mut decoder, mut seq) = (origin.decoder, origin.seq);
    // A `turn` note is written to a process that runs.
    let mut in_process = known.is_some();
    let mut agent_version = String::new();
    for record in journal::read(&dir, origin.at).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        let note: Value = match record.source {
            Source::Engine => serde_json::from_slice(&record.payload).unwrap_or(Value::Null),
            _ => Value::Null,
        };
        let prompt_id = note["prompt_id"].as_str().unwrap_or_default();
        let state_of = |prompt_id: &str| Ok::<_, EngineError>(store.chat_prompt(&chat_id, prompt_id)?.map(|prompt| prompt.state));
        match note["pitwall"].as_str() {
            // A `turn` note that has no row gets its row now.
            Some("turn") => {
                if known != Some(record.at) {
                    turn_no += 1;
                    store.insert_chat_turn(&ChatTurnRow {
                        chat_id: chat_id.clone(),
                        turn_no,
                        turn_id: note["turn_id"].as_str().unwrap_or_default().to_string(),
                        first_seq: seq + 1,
                        segment: record.at.segment,
                        offset: record.at.offset,
                        decoder_version: DECODER_VERSION,
                        decoder_state: decoder.state(),
                    })?;
                }
                // The engine was killed between the note and the row of the prompt.
                if state_of(prompt_id)? == Some(pb::PromptState::Accepted) {
                    store.set_chat_prompt_state(&chat_id, prompt_id, pb::PromptState::Delivered)?;
                }
            }
            // 5. A `prompt` note with no row gets its row. One with a row
            // is accepted until a note that follows says more.
            Some("prompt") if !prompt_id.is_empty() => match state_of(prompt_id)? {
                None => store.insert_chat_prompt(&ChatPromptRow {
                    chat_id: chat_id.clone(),
                    prompt_id: prompt_id.to_string(),
                    state: pb::PromptState::Accepted,
                    segment: record.at.segment,
                    offset: record.at.offset,
                    accepted_ms: record.ts_ms,
                })?,
                Some(pb::PromptState::Accepted) => {}
                Some(_) => store.set_chat_prompt_state(&chat_id, prompt_id, pb::PromptState::Accepted)?,
            },
            Some("cancel") if state_of(prompt_id)? == Some(pb::PromptState::Accepted) => {
                store.set_chat_prompt_state(&chat_id, prompt_id, pb::PromptState::Cancelled)?;
            }
            Some("process") => in_process = true,
            Some("exit") => in_process = false,
            _ => {}
        }
        row.active_ms = record.ts_ms;
        let events = decoder.push(record.source, record.ts_ms, &record.payload, Some(record.at));
        count(events, &mut seq, &mut row, &mut agent_version);
    }
    // 4. The engine was killed while a process ran: the process is gone.
    if in_process {
        let ts = now_ms();
        let note = notes::exit(None, None, "crashed");
        let at = journal.append(Source::Engine, ts, &note).map_err(journal_error)?;
        journal.sync().map_err(journal_error)?;
        row.active_ms = ts;
        count(
            decoder.push(Source::Engine, ts, &note, Some(at)),
            &mut seq,
            &mut row,
            &mut agent_version,
        );
    }
    row.last_seq = seq;
    store.update_chat(&row)?;
    // 5. The usage rows are derived: built again when a number can have changed.
    if rebuild {
        rebuild_usage(&store, paths, &chat_id)?;
    }
    // The queue is the accepted prompts. It does not go on by itself (7.4).
    let mut queue = Vec::new();
    for prompt in store.accepted_chat_prompts(&chat_id)? {
        let at = RecordRef {
            segment: prompt.segment,
            offset: prompt.offset,
        };
        let preview = preview_of(&prompt.prompt_id, &blocks_at(&dir, at)?);
        queue.push(Queued { row: prompt, preview });
    }
    let mut state = State::new(row, journal);
    state.decoder = decoder;
    state.turn_no = turn_no;
    state.queue = queue;
    state.agent_version = agent_version;
    Ok(state)
}

/// Reads a journal to its end and changes nothing. The answer: how many
/// records it holds, and how many bytes follow the last whole record of
/// the newest segment (a torn end, which the next start of the engine
/// cuts). For `pitwall doctor`, beside an engine that runs.
pub fn check_journal(dir: &Path) -> Result<(u64, u64), EngineError> {
    let (mut records, mut end) = (0, None);
    for record in journal::read(dir, RecordRef { segment: 1, offset: 0 }).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        records += 1;
        end = Some((
            record.at.segment,
            record.at.offset + (JOURNAL_RECORD_HEAD + record.payload.len()) as u64,
        ));
    }
    let newest = std::fs::read_dir(dir)
        .map_err(|error| EngineError::internal("the folder of a journal", error))?
        .flatten()
        .filter_map(|entry| {
            let number: u32 = entry.file_name().to_str()?.strip_suffix(".seg")?.parse().ok()?;
            Some((number, entry.metadata().ok()?.len()))
        })
        .max();
    let torn = match (newest, end) {
        (Some((segment, len)), Some((last, good))) if segment == last => len.saturating_sub(good),
        (Some((_, len)), _) => len,
        (None, _) => 0,
    };
    Ok((records, torn))
}

impl Engine {
    /// Reads every chat of the store at the start of the engine. A chat
    /// whose journal does not open stays out, and the log says why: its
    /// commands then answer with an error.
    pub(crate) async fn load_chats(&self) -> Result<(), EngineError> {
        for row in self.store(|s| s.chats())? {
            let (store, paths, chat_id) = (self.inner.options.store.clone(), self.paths().clone(), row.chat_id.clone());
            let loaded = tokio::task::spawn_blocking(move || load(&store, &paths, row))
                .await
                .map_err(|error| EngineError::internal("reading a chat", error))?;
            match loaded {
                Ok(state) => {
                    self.add_chat(state)?;
                }
                Err(error) => tracing::error!(%error, chat = %chat_id, "a chat could not be read at the start of the engine"),
            }
        }
        Ok(())
    }
}
