//! Card E37. What the engine does for each chat at its start
//! (CONTRACTS-3.md section 6.5), and the read-only look at a journal for
//! `pitwall doctor`. Card E413: what the tools put on the command line of
//! a Claude process, and its stop when that changes (CONTRACTS-4.md 10.6);
//! card E417: the same for Codex and OpenCode, and the family of a chat
//! from the entry of its agent.

use std::path::Path;
use std::sync::Arc;

use pitwall_agent::decode::{AgentKind, ChatDecoder, decoder_version};
use pitwall_agent::journal::{self, Journal};
use pitwall_agent::notes::AgentNote;
use pitwall_agent::tools::Family;
use pitwall_agent::{RecordRef, Source, notes};
use pitwall_core::limits::JOURNAL_RECORD_HEAD;
use pitwall_core::limits::SUBAGENTS_ARG_MAX_BYTES;
use pitwall_core::{EngineError, Paths};
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_store::chats::ChatSessionRow;
use pitwall_store::{ChatPromptRow, ChatRow, ChatTurnRow, SharedStore, Store, SubAgentRow};
use serde_json::Value;
use std::collections::{BTreeSet, HashMap, HashSet};

use super::read::{Origin, Stretch, agent_notes, blocks_at, first_stretch, newest_agent_note, rebuild_usage, stretch_of, takes_handoff};
use super::{Chat, NEW_SESSION, Queued, State, Swap, family_of, journal_error, pb_kind, preview_of};
use crate::engine::{Engine, now_ms};
use crate::tool_memory::ChatFacts;

/// The notice of a stop after a change of the tools (CONTRACTS-4.md 10.6).
pub(super) const TOOLS_CHANGED: &str = "The tools changed. They count from the next prompt.";

/// The notice of 12.3.
pub(super) const AGENTS_TOO_LARGE: &str = "The sub-agents are too large for one command line. They are off in this chat.";

/// What the tools give one start of a process (10.5, 12.3, 12.4), and the
/// offered hub names of the chat (5.2): its digest is the one of 10.6, for
/// every kind.
#[derive(Hash)]
pub(super) struct ToolStart {
    /// The names of the built-in tools that are off: for Claude sorted, for
    /// Codex and OpenCode in the order of 10.3.
    pub(super) disallowed: Vec<String>,
    /// Claude: the JSON of `--agents` (empty: no flag). OpenCode: the same
    /// JSON of its sub-agent rows, for the digest only. Else empty.
    pub(super) agents_json: String,
    /// The sub-agents passed `SUBAGENTS_ARG_MAX_BYTES`: the flag is left out.
    pub(super) too_large: bool,
    offered: Vec<String>,
    /// The offered hub names that say `readOnlyHint` (5.2): a mark that
    /// changes restarts the process too (10.6).
    read_only: Vec<String>,
}

impl ToolStart {
    /// The digest of 10.6. Not the prompt, the model or the connection of a
    /// server: these are not in `ToolStart`.
    pub(super) fn digest(&self) -> u64 {
        use std::hash::{Hash, Hasher};
        let mut hasher = std::collections::hash_map::DefaultHasher::new();
        self.hash(&mut hasher);
        hasher.finish()
    }
}

/// The built-in list of a `session_started`, without the hub (10.3).
pub(super) fn builtins_of(tools: &[String]) -> Vec<String> {
    tools.iter().filter(|name| !name.starts_with("mcp__pitwall__")).cloned().collect()
}

/// The JSON of `--agents` (12.3): `model` and `tools` are left out when empty.
fn agents_json(rows: &[SubAgentRow]) -> String {
    if rows.is_empty() {
        return String::new();
    }
    let mut agents = serde_json::Map::new();
    for row in rows {
        let mut agent = serde_json::Map::new();
        agent.insert("description".to_string(), Value::from(row.description.clone()));
        agent.insert("prompt".to_string(), Value::from(row.prompt.clone()));
        if !row.model.is_empty() {
            agent.insert("model".to_string(), Value::from(row.model.clone()));
        }
        if !row.tools.is_empty() {
            agent.insert("tools".to_string(), Value::from(row.tools.clone()));
        }
        agents.insert(row.name.clone(), Value::Object(agent));
    }
    Value::Object(agents).to_string()
}

/// The names of the `builtin:claude:` keys whose state for the chat is
/// `OFF` (10.2 rule 1, 10.5), sorted.
fn disallowed(organization: &HashMap<String, pb::ToolState>, workspace: &HashMap<String, pb::ToolState>) -> Vec<String> {
    let keys: BTreeSet<&String> = organization.keys().chain(workspace.keys()).collect();
    keys.into_iter()
        .filter(|key| workspace.get(*key).or_else(|| organization.get(*key)) == Some(&pb::ToolState::Off))
        .filter_map(|key| key.strip_prefix("builtin:claude:"))
        // A tool of the hub is never a built-in name (10.2 rule 4, 10.3).
        .filter(|name| !name.starts_with("mcp__pitwall__"))
        .map(str::to_string)
        .collect()
}

/// How the notice of a change of account that did not finish starts.
const UNFINISHED: &str = "The change to account";

/// Numbers the stored events of one record, and keeps what the chat row and
/// the next process need of them: the newest turn, and the session of a
/// `session_started` when `sessions` (CONTRACTS-14.md 3.3 rule 4).
fn count(events: Vec<pb::AgentEvent>, seq: &mut u64, kept: &mut Kept, sessions: bool) {
    for event in events.into_iter().filter(|event| event.raw_ref.is_some()) {
        *seq += 1;
        match event.body {
            Some(EventBody::SessionStarted(started)) if sessions => {
                kept.session = started.native_session_id;
                kept.agent_version = started.agent_version;
            }
            Some(EventBody::TurnStarted(_)) => kept.newest_turn = event.turn_id,
            _ => {}
        }
    }
}

/// What a read of a journal keeps of its events for the chat.
#[derive(Default)]
struct Kept {
    /// `native_session_id` of the chat row.
    session: String,
    agent_version: String,
    /// The ID of the newest turn (CONTRACTS-14.md 2.2 step 4).
    newest_turn: String,
}

/// What the journal of a chat gave when it was read at the start.
struct Reread {
    decoder: ChatDecoder,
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
    /// A process of the chat started before (a turn row, or a `process`
    /// note in the part that was read).
    had_process: bool,
    /// The ID of the newest turn.
    newest_turn: String,
    /// The newest note `agent` of the part that was read, with its place,
    /// and whether a turn after it took its handoff (4.4 rule 2).
    agent_note: Option<(RecordRef, AgentNote, bool)>,
    /// The kinds of the rows of `chat_turn` (CONTRACTS-14.md 3.4).
    kinds: HashSet<AgentKind>,
}

/// Steps 2, 3 and 5 of section 6.5: reads the journal from the newest turn
/// to its end, and makes the rows that it finds no row for. After a cut it
/// reads from the start, and every row of `chat_turn` is made again.
///
/// Part 14 (CONTRACTS-14.md 3.3): every row is checked against the version
/// of the kind of its own agent; a read from the start begins with the
/// first stretch (`first`), a read from a row with the agent and the kind
/// of that row; each row made has the agent and the kind of the decoder at
/// its note; and the session of the chat row follows rule 4.
fn reread(store: &Store, dir: &Path, chat_id: &str, row: &mut ChatRow, first: &Stretch, cut: bool) -> Result<Reread, EngineError> {
    let mut rebuild = false;
    // 2. A row of another decoder holds a state that this one cannot read:
    // every row goes. After a cut the journal is read from its start too:
    // a `turn` note or a `cancel` note can be in the lost end while the row
    // of its prompt has its state, and only the notes say what is true.
    let agents = store.turn_agents(chat_id)?;
    let versions: HashMap<String, u32> = store
        .chat_turns(chat_id, 0, u32::MAX)?
        .into_iter()
        .map(|turn| (turn.turn_id, turn.decoder_version))
        .collect();
    let stale = agents
        .iter()
        .any(|agent| versions.get(&agent.turn_id) != Some(&decoder_version(stretch_of(first, Some(agent)).1)));
    let mut newest = store.newest_chat_turn(chat_id)?;
    let origin = match newest.as_ref().filter(|_| !stale && !cut) {
        Some(turn) => {
            let agent = agents.iter().find(|agent| agent.turn_id == turn.turn_id);
            Origin::of(first, Some(turn), agent).ok()
        }
        None => None,
    };
    let mut kinds: HashSet<AgentKind> = HashSet::new();
    let origin = match origin {
        Some(origin) => {
            kinds.extend(agents.iter().map(|agent| stretch_of(first, Some(agent)).1));
            origin
        }
        None => {
            if newest.take().is_some() {
                store.delete_chat_turns(chat_id)?;
                rebuild = true;
            }
            Origin::first(first)
        }
    };
    // 3. From the newest turn to the end.
    let known = newest.as_ref().map(|turn| RecordRef {
        segment: turn.segment,
        offset: turn.offset,
    });
    let mut turn_no = newest.as_ref().map_or(0, |turn| turn.turn_no);
    let (mut decoder, mut seq) = (origin.decoder, origin.seq);
    // A `turn` note is written to a process that runs.
    let mut in_process = known.is_some();
    let mut had_process = known.is_some();
    let mut kept = Kept {
        session: row.native_session_id.clone(),
        newest_turn: newest.map(|turn| turn.turn_id).unwrap_or_default(),
        ..Kept::default()
    };
    let mut changed_to = None;
    // The owner asked for a new session (CONTRACTS-5.md 5.5): the process
    // of before reports the old session until a `process` note.
    let mut forgotten = false;
    // CONTRACTS-14.md 3.3 rule 4: the newest note `agent` of the read.
    let mut agent_note: Option<(RecordRef, AgentNote, bool)> = None;
    for record in journal::read(dir, origin.at).map_err(journal_error)? {
        let record = record.map_err(journal_error)?;
        let note: Value = match record.source {
            Source::Engine => serde_json::from_slice(&record.payload).unwrap_or(Value::Null),
            _ => Value::Null,
        };
        let prompt_id = note["prompt_id"].as_str().unwrap_or_default();
        let state_of = |prompt_id: &str| Ok::<_, EngineError>(store.chat_prompt(chat_id, prompt_id)?.map(|prompt| prompt.state));
        match note["pitwall"].as_str() {
            // A `turn` note that has no row gets its row now, with the
            // agent and the kind of its stretch.
            Some("turn") => {
                if known != Some(record.at) {
                    turn_no += 1;
                    let turn = ChatTurnRow {
                        chat_id: chat_id.to_string(),
                        turn_no,
                        turn_id: note["turn_id"].as_str().unwrap_or_default().to_string(),
                        first_seq: seq + 1,
                        segment: record.at.segment,
                        offset: record.at.offset,
                        decoder_version: decoder_version(decoder.kind()),
                        decoder_state: decoder.state(),
                    };
                    store.insert_chat_turn_of(&turn, decoder.agent(), pb_kind(decoder.kind()))?;
                    kinds.insert(decoder.kind());
                }
                if let Some((_, _, used)) = agent_note.as_mut() {
                    *used |= takes_handoff(&notes::blocks_of(&note["blocks"]));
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
                had_process = true;
                changed_to = None;
                forgotten = false;
            }
            Some("exit") => in_process = false,
            Some("agent") => {
                if let Some(agent) = notes::agent_of(&note) {
                    // Rule 4: the agent of now takes its session from a
                    // `session_started` after its note, else from its row
                    // of `chat_session`. A change that did not finish
                    // leaves the row as it is (2.5 rule 1).
                    if agent.to == row.agent {
                        kept.session = store
                            .chat_sessions(chat_id)?
                            .into_iter()
                            .find(|session| session.agent == agent.to)
                            .map(|session| session.native_session_id)
                            .unwrap_or_default();
                        kept.agent_version.clear();
                    }
                    agent_note = Some((record.at, agent, false));
                }
            }
            _ => {}
        }
        row.active_ms = record.ts_ms;
        let events = decoder.push(record.source, record.ts_ms, &record.payload, Some(record.at));
        let sessions = agent_note.as_ref().is_none_or(|(_, agent, _)| agent.to == row.agent);
        count(events, &mut seq, &mut kept, sessions);
        if forgotten {
            kept.session.clear();
        }
    }
    row.native_session_id = kept.session;
    Ok(Reread {
        decoder,
        seq,
        turn_no,
        in_process,
        agent_version: kept.agent_version,
        rebuild,
        changed_to,
        had_process,
        newest_turn: kept.newest_turn,
        agent_note,
        kinds,
    })
}

/// CONTRACTS-14.md section 6 rule 1: a chat that a move brought in has an
/// empty `first_agent` and no row of `chat_session`. Before its journal is
/// read, the notes `agent` of it (the records of the source 3 only) give
/// `first_agent` (the `from` of the first one, else the agent of the
/// chat), and each agent that a note names, other than the agent of the
/// chat, with no row gets one with every value empty. The answer is
/// `first_agent`.
fn find_agents(store: &Store, dir: &Path, row: &ChatRow) -> Result<String, EngineError> {
    let notes = agent_notes(dir)?;
    let first = notes
        .first()
        .map(|(_, note)| note.from.clone())
        .filter(|from| !from.is_empty())
        .unwrap_or_else(|| row.agent.clone());
    let mut known: HashSet<String> = store
        .chat_sessions(&row.chat_id)?
        .into_iter()
        .map(|session| session.agent)
        .collect();
    for (_, note) in &notes {
        for agent in [&note.from, &note.to] {
            if agent.is_empty() || *agent == row.agent || !known.insert(agent.clone()) {
                continue;
            }
            store.put_chat_session(&ChatSessionRow {
                chat_id: row.chat_id.clone(),
                agent: agent.clone(),
                ..ChatSessionRow::default()
            })?;
        }
    }
    store.set_first_agent(&row.chat_id, &first)?;
    Ok(first)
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
    // CONTRACTS-14.md section 6: a chat that a move brought in finds its
    // agents first. Then the first stretch of its journal (3.3 rule 2).
    let agents = store.chat_agents(&chat_id)?;
    let first_agent = match agents.first_agent.as_str() {
        "" => find_agents(&store, &dir, &row)?,
        named => named.to_string(),
    };
    let first = first_stretch(&store, &dir, &row, &first_agent)?;
    let mut read = reread(&store, &dir, &chat_id, &mut row, &first, cut)?;
    if !cut && read.seq < counted {
        cut = true;
        read = reread(&store, &dir, &chat_id, &mut row, &first, cut)?;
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
        had_process,
        newest_turn,
        agent_note,
        kinds,
        ..
    } = read;
    let mut own_note = |decoder: &mut ChatDecoder, row: &mut ChatRow, seq: &mut u64, agent_version: &mut String, note: &[u8]| {
        let ts = now_ms();
        let at = journal.append(Source::Engine, ts, note).map_err(journal_error)?;
        journal.sync().map_err(journal_error)?;
        row.active_ms = ts;
        let mut kept = Kept {
            session: std::mem::take(&mut row.native_session_id),
            agent_version: std::mem::take(agent_version),
            newest_turn: String::new(),
        };
        count(decoder.push(Source::Engine, ts, note, Some(at)), seq, &mut kept, true);
        row.native_session_id = kept.session;
        *agent_version = kept.agent_version;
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
    // that nothing of that turn lives in memory only. Never for a chat of
    // a model provider: no limit rule holds for it (CONTRACTS-5.md 12.4),
    // and its decoder cannot know the entry.
    let model_provider = store.agent(&row.agent)?.is_some_and(|agent| agent.model_provider.is_some());
    if !model_provider && decoder.limit_turn().is_some_and(|limit| limit.wait.is_none()) {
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
    // CONTRACTS-14.md 2.5 rule 1 and 4.4 rule 2: the newest note `agent`.
    // When the part that was read holds none, the whole journal is looked
    // at, but only for a chat whose agent may have changed (its first agent
    // is another one, or it has a row of `chat_session`).
    let agent_note = match agent_note {
        Some(found) => Some(found),
        None if first_agent != row.agent || !store.chat_sessions(&chat_id)?.is_empty() => newest_agent_note(&dir)?,
        None => None,
    };
    let kind = decoder.kind();
    let mut state = State::new(row, journal, kind);
    state.first = first;
    state.next_agent = agents.next_agent;
    state.newest_turn = newest_turn;
    state.kinds = kinds;
    if let Some((at, mut note, used)) = agent_note {
        // The engine died between the note and the rows, or step 3 or 4
        // of the change failed: the open finishes it (2.5 rule 1).
        if note.to != state.row.agent {
            state.unfinished = Some(note.clone());
        }
        // A refused resume emptied the session of the agent of now, and its
        // second note is missing (section 5 rule 2): the next turn gets the
        // whole chat, as that note would give it, also when a turn took the
        // handoff of this one.
        let whole = note.to == state.row.agent && note.resume && state.row.native_session_id.is_empty();
        if whole {
            note.resume = false;
        }
        state.swap = Swap {
            due: whole || (note.turns > 0 && !used),
            note: Some((at, note)),
            whole,
        };
    }
    state.had_process = had_process;
    state.model_provider = model_provider;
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
    /// What `ToolMemory` needs to know of a chat (CONTRACTS-4.md 21.2): the
    /// organization of its workspace, its family from the entry of its agent
    /// in the registry (`chats::family_of`; none when that entry is gone),
    /// and whether a `run_agent` call made it. The one source of these
    /// facts: the hub, the panel, the start of a process and the digest of
    /// 10.6 all read them here.
    pub(crate) fn tool_facts(&self, chat_id: &str, workspace_id: &str, agent_id: &str) -> Result<ChatFacts, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let (agent, parent) = self.store(|s| Ok((s.agent(agent_id)?, s.parent_chat_id(chat_id)?)))?;
        Ok(ChatFacts {
            chat_id: chat_id.to_string(),
            organization_id: project.organization_id,
            workspace_id: workspace_id.to_string(),
            family: agent.as_ref().and_then(family_of),
            nested: !parent.is_empty(),
        })
    }

    /// What `ToolMemory` needs to know of the chat of a row.
    fn facts_of(&self, row: &ChatRow) -> Result<ChatFacts, EngineError> {
        self.tool_facts(&row.chat_id, &row.workspace_id, &row.agent)
    }

    /// What the tools give the next start of the process of a chat.
    pub(super) async fn tool_start(&self, row: &ChatRow) -> Result<ToolStart, EngineError> {
        let facts = self.facts_of(row)?;
        self.tool_start_of(&facts).await
    }

    /// What the tools give a start of the process of a chat with these
    /// facts, by its family (10.5, 12.3, 12.4): the built-in tools that are
    /// off (Claude: every `builtin:claude:` key that is `OFF`; Codex and
    /// OpenCode: those of the fixed list of 10.3), the sub-agents of the
    /// family (Claude: the JSON of `--agents`, empty above
    /// `SUBAGENTS_ARG_MAX_BYTES`; OpenCode: the same JSON of its rows, for
    /// the digest only, since `acp::wire` makes the entries of 12.4), and
    /// the offered hub names. A chat with no family has the hub names only.
    pub(super) async fn tool_start_of(&self, facts: &ChatFacts) -> Result<ToolStart, EngineError> {
        let memory = self.tool_memory().await?;
        let (disallowed, subagents) = match facts.family {
            Some(Family::Claude) => {
                let input = memory.input_for(facts);
                let rows = self.store(|s| s.subagents_of(&facts.organization_id, Family::Claude.name()))?;
                (disallowed(&input.organization, &input.workspace), rows)
            }
            Some(Family::OpenCode) => (
                memory.off_builtins(facts),
                self.store(|s| s.subagents_of(&facts.organization_id, Family::OpenCode.name()))?,
            ),
            Some(Family::Codex) => (memory.off_builtins(facts), Vec::new()),
            None => (Vec::new(), Vec::new()),
        };
        let mut agents_json = agents_json(&subagents);
        let too_large = facts.family == Some(Family::Claude) && agents_json.len() > SUBAGENTS_ARG_MAX_BYTES;
        if too_large {
            agents_json.clear();
        }
        Ok(ToolStart {
            disallowed,
            agents_json,
            too_large,
            offered: memory.offered_names(facts),
            read_only: memory.read_only_names(facts),
        })
    }

    /// Keeps on the run of a Codex or ACP process, under the lock of the
    /// chat, the digest of 10.6 that its start built beside the lock
    /// (`given`). The tools may have changed while that start ran its side
    /// commands, and then the hook saw no process: so the digest of now is
    /// made again here, and when it differs (or cannot be made) the run is
    /// stale, with the notice of 10.6. The process then stops before its
    /// first prompt, and the next one starts with the tools of now (check of
    /// E417, finding 1). Claude builds its tools under the lock already.
    pub(super) async fn keep_digest(&self, chat: &Chat, st: &mut State, given: u64) {
        let now = match self.tool_start(&st.row).await {
            Ok(tools) => Some(tools.digest()),
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "the tools of a start could not be read again: the process starts again before its first prompt");
                None
            }
        };
        let Some(run) = st.run.as_mut() else { return };
        run.digest = given;
        if now != Some(given) {
            run.stale = true;
            self.notice(chat, st, pb::NoticeLevel::Info, TOOLS_CHANGED);
        }
    }

    /// The body of the hook `tools_changed` (10.6 rule 2): each live
    /// process of the organization (empty: every one) or the workspace
    /// (empty: all of the organization) whose digest changed stops, an idle
    /// one now, one in a turn or one that starts when no turn runs. Every
    /// kind: each start sets the digest of what it gave its process.
    pub(super) async fn restart_for_tools(&self, organization_id: &str, workspace_id: &str) {
        let chats: Vec<Arc<Chat>> = match self.chats().all.lock() {
            Ok(all) => all.values().cloned().collect(),
            Err(_) => return tracing::error!("the tools changed, and the list of chats could not be read: its lock is poisoned"),
        };
        for chat in chats {
            if !workspace_id.is_empty() && chat.workspace_id != workspace_id {
                continue;
            }
            // The digest is made under the lock of the chat: of two hook
            // tasks, the one that takes the lock last reads the newest
            // tools, so an older digest never clears a stop that is needed.
            let mut st = chat.state.lock().await;
            // Every kind: Claude and Codex have the tools on their command
            // line, OpenCode in its variable, and each its hub names.
            if st.process.is_none() {
                continue;
            }
            let tools = match self.facts_of(&st.row) {
                Ok(facts) if !organization_id.is_empty() && facts.organization_id != organization_id => continue,
                Ok(facts) => self.tool_start_of(&facts).await,
                Err(error) => Err(error),
            };
            let digest = match tools {
                Ok(tools) => tools.digest(),
                Err(error) => {
                    tracing::error!(%error, chat = %chat.chat_id, "the tools changed, and the digest of a chat could not be made");
                    continue;
                }
            };
            let Some(run) = st.run.as_mut() else { continue };
            let was = std::mem::replace(&mut run.stale, run.digest != digest);
            let (stale, ready) = (run.stale, run.ready);
            if stale && !was {
                self.notice(&chat, &mut st, pb::NoticeLevel::Info, TOOLS_CHANGED);
            }
            if stale && ready && st.turn.is_none() {
                self.begin_stop(&chat, &mut st, "stopped");
                // A head that waits for its pictures starts on the next process.
                st.want_start |= st.loading && (st.again.is_some() || !st.queue.is_empty());
            }
            self.publish_chat(&mut st);
        }
    }

    /// A `session_started` of a Claude chat brought its built-in list
    /// (10.3): it is kept in memory, and the `agent_tools` row of `claude`
    /// is written when it differs (4.2 rule 4). A failure is logged.
    pub(super) async fn keep_builtins(&self, row: &ChatRow, tools: Vec<String>) {
        match self.facts_of(row) {
            Ok(facts) if facts.family == Some(Family::Claude) => {}
            Ok(_) => return,
            Err(error) => return tracing::error!(%error, chat = %row.chat_id, "the built-in tools of a chat could not be kept"),
        }
        let kept = async {
            let memory = self.tool_memory().await?;
            self.store(|s| {
                if s.agent_tools(Family::Claude.name())?.as_ref() != Some(&tools) {
                    s.set_agent_tools(Family::Claude.name(), &tools, now_ms())?;
                }
                memory.set_chat_builtins(&row.chat_id, Family::Claude, tools.clone());
                Ok(())
            })
        };
        if let Err(error) = kept.await {
            tracing::error!(%error, chat = %row.chat_id, "the built-in tools of a chat could not be kept");
        }
    }

    /// Reads every chat of the store at the start of the engine. A chat
    /// whose journal does not open stays out, and the log says why: its
    /// commands then answer with an error.
    ///
    /// The chats of a workspace with an open `move_in` intent at step 6 or
    /// later stay out (CONTRACTS-8.md 7.11 step 1): their rows and journals
    /// may be those of an old copy that is being replaced, and step 12 of
    /// that move loads them (`load_one_chat`). So a crash in between never
    /// cuts a journal that moved away.
    pub(crate) async fn load_chats(&self) -> Result<(), EngineError> {
        let mut parents = self.store(|s| s.parent_chat_ids())?;
        let moving_in: BTreeSet<String> = self
            .store(|s| s.open_intents())?
            .into_iter()
            .filter(|intent| intent.kind == crate::engine::MOVE_IN && intent.step >= 6)
            .map(|intent| intent.subject_id)
            .collect();
        for row in self.store(|s| s.chats())? {
            if moving_in.contains(&row.workspace_id) {
                tracing::info!(chat = %row.chat_id, "a chat of a workspace that moves in is read by its move");
                continue;
            }
            let chat_id = row.chat_id.clone();
            match self.load_row(row).await? {
                Ok(mut state) => {
                    state.parent_chat_id = parents.remove(&chat_id).unwrap_or_default();
                    let chat = self.add_chat(state)?;
                    self.open_change(&chat).await;
                }
                Err(error) => tracing::error!(%error, chat = %chat_id, "a chat could not be read at the start of the engine"),
            }
        }
        self.sweep_uploads().await;
        Ok(())
    }

    /// Makes one chat of the store a chat of the running engine, as
    /// `load_chats` does at a start: the open of CONTRACTS-3.md 6.5 (with no
    /// `chat_turn` row it reads the journal from its start and makes the
    /// rows of `chat_turn` and `chat_prompt`), its `parent_chat_id`, then the
    /// chat joins the others and goes on the `host` stream, as a new chat of
    /// `create_chat` does. For a chat that a move brought (CONTRACTS-8.md
    /// 7.8 step 12, 8.1). A chat that is a chat of the engine already (step
    /// 12 that runs again) is left as it is. A journal that does not open is
    /// the error.
    // Not used until card E807b is merged: it calls this at step 12.
    #[allow(dead_code)]
    pub(crate) async fn load_one_chat(&self, row: ChatRow) -> Result<(), EngineError> {
        if self.chats().all.lock().map_err(super::poisoned)?.contains_key(&row.chat_id) {
            return Ok(());
        }
        let parent = self.store(|s| s.parent_chat_id(&row.chat_id))?;
        let mut state = self.load_row(row).await??;
        state.parent_chat_id = parent;
        let chat = self.add_chat(state)?;
        self.open_change(&chat).await;
        self.publish_chat(&mut *chat.state.lock().await);
        Ok(())
    }

    /// `load` on a blocking thread. The outer error: the thread did not end.
    async fn load_row(&self, row: ChatRow) -> Result<Result<State, EngineError>, EngineError> {
        let (store, paths) = (self.inner.options.store.clone(), self.paths().clone());
        tokio::task::spawn_blocking(move || load(&store, &paths, row))
            .await
            .map_err(|error| EngineError::internal("reading a chat", error))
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
    fn e413_a_workspace_row_wins_and_only_claude_builtins_are_off() {
        let organization = HashMap::from([
            ("builtin:claude:Bash".to_string(), pb::ToolState::Off),
            ("builtin:claude:Read".to_string(), pb::ToolState::Off),
            ("builtin:opencode:bash".to_string(), pb::ToolState::Off),
            ("hub:run_agent".to_string(), pb::ToolState::Off),
        ]);
        let workspace = HashMap::from([
            ("builtin:claude:Read".to_string(), pb::ToolState::On),
            ("builtin:claude:WebSearch".to_string(), pb::ToolState::Off),
        ]);
        assert_eq!(disallowed(&organization, &workspace), ["Bash", "WebSearch"]);
    }

    /// Code check 2, finding 15: a `builtin:claude:` key with the name of a
    /// tool of the hub never reaches `--disallowedTools`. The old code gave
    /// `mcp__pitwall__workspace_info`, a locked tool.
    #[test]
    fn e413_a_hub_name_is_never_disallowed() {
        let organization = HashMap::from([
            ("builtin:claude:mcp__pitwall__workspace_info".to_string(), pb::ToolState::Off),
            ("builtin:claude:Bash".to_string(), pb::ToolState::Off),
        ]);
        assert_eq!(disallowed(&organization, &HashMap::new()), ["Bash"]);
    }

    #[test]
    fn e413_the_digest_follows_the_offered_names() {
        let start = |offered: &[&str]| ToolStart {
            disallowed: Vec::new(),
            agents_json: String::new(),
            too_large: false,
            offered: offered.iter().map(|name| name.to_string()).collect(),
            read_only: Vec::new(),
        };
        assert_eq!(start(&["workspace_info"]).digest(), start(&["workspace_info"]).digest());
        assert_ne!(
            start(&["workspace_info"]).digest(),
            start(&["run_agent", "workspace_info"]).digest()
        );
        assert_eq!(builtins_of(&["Bash".to_string(), "mcp__pitwall__run_agent".to_string()]), ["Bash"]);
    }

    /// Check of E417, finding 2: the same hub names with another read-only
    /// mark give another digest, so a live Codex process that holds the old
    /// hint is restarted.
    #[test]
    fn e417_the_digest_follows_the_read_only_marks() {
        let start = |read_only: &[&str]| ToolStart {
            disallowed: Vec::new(),
            agents_json: String::new(),
            too_large: false,
            offered: vec!["srv__x_y".to_string(), "workspace_info".to_string()],
            read_only: read_only.iter().map(|name| name.to_string()).collect(),
        };
        let marked = start(&["srv__x_y", "workspace_info"]).digest();
        assert_eq!(marked, start(&["srv__x_y", "workspace_info"]).digest());
        assert_ne!(marked, start(&["workspace_info"]).digest());
    }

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
