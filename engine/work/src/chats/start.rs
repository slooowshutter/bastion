//! Card E37. What the engine does for each chat at its start
//! (CONTRACTS-3.md section 6.5), and the read-only look at a journal for
//! `pitwall doctor`.

use std::path::Path;

use pitwall_agent::decode::{AnyDecoder, decoder_version};
use pitwall_agent::journal::{self, Journal};
use pitwall_agent::{RecordRef, Source, notes};
use pitwall_core::limits::JOURNAL_RECORD_HEAD;
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_store::{ChatPromptRow, ChatRow, ChatTurnRow, SharedStore, Store};
use serde_json::Value;

use super::read::{Origin, blocks_at, rebuild_usage};
use super::{NEW_SESSION, Queued, State, journal_error, preview_of, read_kind};
use crate::engine::{Engine, now_ms};

/// How the notice of a change of account that did not finish starts.
const UNFINISHED: &str = "The change to account";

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

/// What the journal of a chat gave when it was read at the start.
struct Reread {
    decoder: AnyDecoder,
    /// The number of the last stored event.
    seq: u64,
    turn_no: u32,
    /// The journal ends inside a process.
    in_process: bool,
    agent_version: String,
    /// Rows of `chat_turn` were removed: the usage rows are built again.
    rebuild: bool,
    /// The account of an `account` note that no process and no word of
    /// the engine followed: the engine may have been killed in that change.
    changed_to: Option<String>,
}

/// Steps 2, 3 and 5 of section 6.5: reads the journal from the newest turn
/// to its end, and makes the rows that it finds no row for. After a cut it
/// reads from the start, and every row of `chat_turn` is made again.
fn reread(store: &Store, dir: &Path, chat_id: &str, row: &mut ChatRow, cut: bool) -> Result<Reread, EngineError> {
    let kind = read_kind(&row.agent);
    let version = decoder_version(kind);
    let mut rebuild = false;
    // 2. The rows of another decoder hold states that this one cannot read.
    // After a cut the journal is read from its start too: a `turn` note or
    // a `cancel` note can be in the lost end while the row of its prompt
    // has its state, and only the notes say what is true.
    let mut newest = store.newest_chat_turn(chat_id)?;
    let origin = match newest.as_ref().filter(|turn| turn.decoder_version == version && !cut) {
        Some(turn) => Origin::of(kind, Some(turn)).ok(),
        None => None,
    };
    let origin = match origin {
        Some(origin) => origin,
        None => {
            if newest.take().is_some() {
                store.delete_chat_turns(chat_id)?;
                rebuild = true;
            }
            Origin::start(kind)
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
    let mut changed_to = None;
    // The owner asked for a new session (CONTRACTS-5.md 5.5): the process
    // of before reports the old session until a `process` note.
    let mut forgotten = false;
    for record in journal::read(dir, origin.at).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        let note: Value = match record.source {
            Source::Engine => serde_json::from_slice(&record.payload).unwrap_or(Value::Null),
            _ => Value::Null,
        };
        let prompt_id = note["prompt_id"].as_str().unwrap_or_default();
        let state_of = |prompt_id: &str| Ok::<_, EngineError>(store.chat_prompt(chat_id, prompt_id)?.map(|prompt| prompt.state));
        match note["pitwall"].as_str() {
            // A `turn` note that has no row gets its row now.
            Some("turn") => {
                if known != Some(record.at) {
                    turn_no += 1;
                    store.insert_chat_turn(&ChatTurnRow {
                        chat_id: chat_id.to_string(),
                        turn_no,
                        turn_id: note["turn_id"].as_str().unwrap_or_default().to_string(),
                        first_seq: seq + 1,
                        segment: record.at.segment,
                        offset: record.at.offset,
                        decoder_version: version,
                        decoder_state: decoder.state(),
                    })?;
                }
                // The engine was killed between the note and the row of the prompt.
                if state_of(prompt_id)? == Some(pb::PromptState::Accepted) {
                    store.set_chat_prompt_state(chat_id, prompt_id, pb::PromptState::Delivered)?;
                }
            }
            // 5. A `prompt` note with no row gets its row. One with a row
            // is accepted until a note that follows says more.
            Some("prompt") if !prompt_id.is_empty() => match state_of(prompt_id)? {
                None => store.insert_chat_prompt(&ChatPromptRow {
                    chat_id: chat_id.to_string(),
                    prompt_id: prompt_id.to_string(),
                    state: pb::PromptState::Accepted,
                    segment: record.at.segment,
                    offset: record.at.offset,
                    accepted_ms: record.ts_ms,
                })?,
                Some(pb::PromptState::Accepted) => {}
                Some(_) => store.set_chat_prompt_state(chat_id, prompt_id, pb::PromptState::Accepted)?,
            },
            Some("cancel") if state_of(prompt_id)? == Some(pb::PromptState::Accepted) => {
                store.set_chat_prompt_state(chat_id, prompt_id, pb::PromptState::Cancelled)?;
            }
            Some("account") => changed_to = note["to"].as_str().map(str::to_string),
            Some("notice") if note["text"].as_str().is_some_and(|text| text.starts_with(UNFINISHED)) => changed_to = None,
            Some("notice") if note["text"].as_str() == Some(NEW_SESSION) => forgotten = true,
            Some("process") => {
                in_process = true;
                changed_to = None;
                forgotten = false;
            }
            Some("exit") => in_process = false,
            _ => {}
        }
        row.active_ms = record.ts_ms;
        let events = decoder.push(record.source, record.ts_ms, &record.payload, Some(record.at));
        count(events, &mut seq, row, &mut agent_version);
        if forgotten {
            row.native_session_id.clear();
        }
    }
    Ok(Reread {
        decoder,
        seq,
        turn_no,
        in_process,
        agent_version,
        rebuild,
        changed_to,
    })
}

/// The five steps of section 6.5 for one chat. Blocking: it reads the
/// journal from the newest turn to its end.
fn load(store: &SharedStore, paths: &Paths, mut row: ChatRow) -> Result<State, EngineError> {
    let store = store
        .lock()
        .map_err(|_| EngineError::internal("the store", "its lock is poisoned"))?;
    let chat_id = row.chat_id.clone();
    let dir = paths.chat(&chat_id);
    // 1. A journal that lost its end: a new epoch, and no row points past
    // the end. A torn record tells it. A crash of the host can also take
    // whole records: then the store is ahead of the journal, with a row
    // whose place is at or after the end, or with more events counted
    // than the journal gives.
    let mut journal = Journal::open(&dir).map_err(journal_error)?;
    let end = journal.end();
    let past_the_end = store.delete_chat_turns_from(&chat_id, end.segment, end.offset)?
        + store.delete_chat_prompts_from(&chat_id, end.segment, end.offset)?;
    let mut cut = journal.cut_at_open() != 0 || past_the_end != 0;
    let counted = row.last_seq;
    let mut read = reread(&store, &dir, &chat_id, &mut row, cut)?;
    if !cut && read.seq < counted {
        cut = true;
        read = reread(&store, &dir, &chat_id, &mut row, cut)?;
    }
    if cut {
        row.cuts += 1;
    }
    let rebuild = cut || read.rebuild;
    let Reread {
        mut decoder,
        mut seq,
        turn_no,
        in_process,
        mut agent_version,
        changed_to,
        ..
    } = read;
    let mut own_note = |decoder: &mut AnyDecoder, row: &mut ChatRow, seq: &mut u64, agent_version: &mut String, note: &[u8]| {
        let ts = now_ms();
        let at = journal.append(Source::Engine, ts, note).map_err(journal_error)?;
        journal.sync().map_err(journal_error)?;
        row.active_ms = ts;
        count(decoder.push(Source::Engine, ts, note, Some(at)), seq, row, agent_version);
        Ok::<(), EngineError>(())
    };
    // 4. The engine was killed while a process ran: the process is gone.
    if in_process {
        let note = notes::exit(None, None, "crashed");
        own_note(&mut decoder, &mut row, &mut seq, &mut agent_version, &note)?;
    }
    // The engine was killed between the note of a change of account and
    // the row of the chat (CONTRACTS-6.md 9.1): the copy of the transcript
    // may not be whole, so the chat stays where the row says.
    if let Some(to) = changed_to.filter(|to| *to != row.account) {
        let text = format!("{UNFINISHED} {to} did not finish; this chat stays on {}.", row.account);
        let note = notes::notice(pb::NoticeLevel::Warning, &text);
        own_note(&mut decoder, &mut row, &mut seq, &mut agent_version, &note)?;
    }
    // A turn ended at a limit, and the engine stopped before it started
    // that turn again or wrote that the chat waits (9.2): it waits, so
    // that nothing of that turn lives in memory only.
    if decoder.limit_turn().is_some_and(|limit| limit.wait.is_none()) {
        own_note(&mut decoder, &mut row, &mut seq, &mut agent_version, &notes::limit_wait(0))?;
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
    let capabilities = store.chat_capabilities(&chat_id)?;
    let mut state = State::new(row, journal);
    state.capabilities = capabilities;
    state.decoder = decoder;
    state.turn_no = turn_no;
    state.queue = queue;
    state.agent_version = agent_version;
    // A chat that waited at a limit still waits (CONTRACTS-6.md 9.2).
    if state.limit_wait().is_some() {
        state.session = pb::SessionState::LimitWait;
    }
    Ok(state)
}

/// Reads a journal to its end and changes nothing. The answer: how many
/// records it holds, and how many bytes follow the last whole record of
/// the newest segment (a torn end, which the next start of the engine
/// cuts). For `pitwall doctor`, beside an engine that runs.
pub fn check_journal(dir: &Path) -> Result<(u64, u64), EngineError> {
    check_journal_with(dir, || ())
}

/// `check_journal`, with a moment between its two looks at the folder: a
/// test lets the engine write there.
fn check_journal_with(dir: &Path, between: impl FnOnce()) -> Result<(u64, u64), EngineError> {
    // The length first: a record that the engine writes after this look is
    // read below, and must not count as bytes that are no record.
    let newest = std::fs::read_dir(dir)
        .map_err(|error| EngineError::internal("the folder of a journal", error))?
        .flatten()
        .filter_map(|entry| {
            let number: u32 = entry.file_name().to_str()?.strip_suffix(".seg")?.parse().ok()?;
            Some((number, entry.metadata().ok()?.len()))
        })
        .max();
    between();
    let (mut records, mut end) = (0, None);
    for record in journal::read(dir, RecordRef { segment: 1, offset: 0 }).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        records += 1;
        end = Some((
            record.at.segment,
            record.at.offset + (JOURNAL_RECORD_HEAD + record.payload.len()) as u64,
        ));
    }
    let torn = match (newest, end) {
        (Some((segment, len)), Some((last, good))) if segment == last => len.saturating_sub(good),
        // The engine started the next segment since the look: this one
        // was read to its end.
        (Some((segment, _)), Some((last, _))) if segment < last => 0,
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
        self.sweep_uploads().await;
        Ok(())
    }

    /// Uploads that did not end go after `UPLOAD_PART_MAX_AGE`
    /// (CONTRACTS-3.md 15.1 rule 8). A failure is logged, never fatal.
    async fn sweep_uploads(&self) {
        let workspaces = match self.store(|s| s.workspaces()) {
            Ok(workspaces) => workspaces,
            Err(error) => return tracing::error!(%error, "old uploads were not swept: the store did not give the workspaces"),
        };
        let folders: Vec<_> = workspaces
            .iter()
            .filter_map(|workspace| {
                let project = self.project(&workspace.project_id).ok()?;
                Some(crate::engine::workspace_folder(self.paths(), &project, workspace))
            })
            .collect();
        let swept = tokio::task::spawn_blocking(move || {
            let now = std::time::SystemTime::now();
            for folder in folders {
                match crate::attachments::sweep_parts(&folder, now, pitwall_core::limits::UPLOAD_PART_MAX_AGE) {
                    Ok(0) => {}
                    Ok(count) => tracing::info!(count, "old uploads that did not end were removed"),
                    Err(error) => tracing::warn!(%error, "old uploads of a workspace could not be removed"),
                }
            }
        })
        .await;
        if let Err(error) = swept {
            tracing::error!(%error, "the sweep of old uploads failed");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e37_the_check_of_a_journal_does_not_fail_for_a_record_that_comes_while_it_reads() {
        let temp = tempfile::tempdir().expect("temp dir");
        let dir = temp.path().join("chat");
        let mut journal = Journal::open_with(&dir, 64).expect("open");
        journal.append(Source::Agent, 1, b"one").expect("append");
        // A chat runs: the engine writes a record while doctor looks.
        let checked = check_journal_with(&dir, || {
            journal.append(Source::Agent, 2, b"two").expect("append");
        });
        let (records, torn) = checked.expect("the check");
        assert_eq!(torn, 0, "a whole record is no torn end");
        assert!((1..=2).contains(&records));
        // Also when that record starts the next segment.
        for ts in 3..6 {
            journal.append(Source::Agent, ts, &[b'x'; 40]).expect("append");
        }
        assert_eq!(journal.end().offset, 0, "the segment is full");
        let checked = check_journal_with(&dir, || {
            journal.append(Source::Agent, 9, b"next").expect("append");
        });
        assert_eq!(checked.expect("the check").1, 0);
        // Bytes that are no record are still found.
        drop(journal);
        let newest = std::fs::read_dir(&dir)
            .expect("the folder")
            .flatten()
            .map(|entry| entry.path())
            .max()
            .expect("a segment");
        std::fs::OpenOptions::new()
            .append(true)
            .open(newest)
            .and_then(|mut file| std::io::Write::write_all(&mut file, &[7; 11]))
            .expect("append");
        assert_eq!(check_journal(&dir).expect("the check").1, 11);
    }
}
