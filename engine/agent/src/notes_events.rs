//! The lead's. What every decoder does the same way (CONTRACTS-5.md 3.7):
//! the events of the notes of the engine (CONTRACTS-3.md 5.3: `prompt`,
//! `turn`, `cancel`, `process`, `notice`, `approval`, `exit`, `checkpoint`,
//! `restore`; CONTRACTS-6.md 9: `account`, `limit_wait`; CONTRACTS-4.md 9
//! rule 9: `hub_approval`, `nested_run`), and the limits of
//! CONTRACTS-3.md 5.6 that every event gets as the last step.
//!
//! This code was the note part of the Claude decoder (card E34). It moved
//! here with no change of an event: the same notes give the same events in
//! the same order for every kind. A decoder keeps its own state and lets
//! this file read and change it through `NoteState`.

use std::collections::BTreeMap;

use bastion_core::limits::{
    EVENT_LIST_MAX, EVENT_NAME_MAX_BYTES, EVENT_TEXT_MAX_BYTES, ITEM_BLOCKS_EVENT_MAX_BYTES, ITEM_TEXT_EVENT_MAX_BYTES,
    PROMPT_PREVIEW_MAX_BYTES, START_CHILD_TEXT_MAX_BYTES, START_CHILDREN_MAX, TOOL_INPUT_EVENT_MAX_BYTES, TOOL_OUTPUT_EVENT_MAX_BYTES,
    TOOL_TITLE_MAX,
};
use bastion_core::text::{self, shorten};
use bastion_protocol::pb;
use bastion_protocol::pb::agent_event::Body;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::decoder_core::{Events, item_completed, item_updated, notice, resolved, running_again, session_state};
use crate::notes;

/// What `input_json` holds when the input is not sent (CONTRACTS-3.md 5.6).
pub const CUT_INPUT: &str = "{\"cut\":true}";

/// The open turn of a decoder, as the shared rows read it: its ID, and by
/// ID its tool calls with no result and its pending approvals.
pub struct OpenTurn<'a, C, A> {
    pub turn_id: &'a str,
    pub calls: &'a BTreeMap<String, C>,
    pub approvals: &'a BTreeMap<String, A>,
}

/// What a decoder keeps of a pending approval.
pub trait Pending {
    /// A pending approval of the tool call `item_id` with no JSON `id` to
    /// answer: an engine question (CONTRACTS-4.md section 9, `item_id`
    /// empty), or a request of Claude, which the engine answers by its
    /// request ID.
    fn of_item(item_id: &str) -> Self;
    /// The item ID of its tool call, empty for an engine question.
    fn item_id(self) -> String;
}

/// Claude keeps the item ID alone.
impl Pending for String {
    fn of_item(item_id: &str) -> String {
        item_id.to_string()
    }

    fn item_id(self) -> String {
        self
    }
}

/// A pending request of a JSON-RPC agent (Codex, ACP): its JSON `id`, kept
/// to answer it (CONTRACTS-5.md 4.4 rule 4), null for an engine question,
/// and the item ID of its tool call.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AgentApproval {
    pub id: Value,
    pub item_id: String,
}

impl Pending for AgentApproval {
    fn of_item(item_id: &str) -> AgentApproval {
        AgentApproval {
            id: Value::Null,
            item_id: item_id.to_string(),
        }
    }

    fn item_id(self) -> String {
        self.item_id
    }
}

/// What the rows of the notes read and change in the state of a decoder.
pub trait NoteState {
    /// What the decoder keeps of a tool call with no result.
    type Call;
    /// What the decoder keeps of a pending approval.
    type Approval: Pending;
    /// The open turn, `None` with no open turn.
    fn turn(&self) -> Option<OpenTurn<'_, Self::Call, Self::Approval>>;
    /// The pending approvals of the open turn, to change. `None` with no
    /// open turn.
    fn approvals_mut(&mut self) -> Option<&mut BTreeMap<String, Self::Approval>>;
    /// A `turn` note opens this turn. It replaces an open turn with no
    /// `turn_completed`, and the chat waits at no limit any more.
    fn open_turn(&mut self, turn_id: &str, prompt_id: &str);
    /// A `process` note: no turn is open, and what a decoder counts for
    /// one process starts again.
    fn process_started(&mut self);
    /// The owner denied this tool call: its result is `DECLINED`.
    fn deny_call(&mut self, item_id: &str);
    /// The item of a tool call of the open turn with this status, from what
    /// the state keeps of it. No input, no output.
    fn call_item(&self, item_id: &str, status: pb::ToolStatus) -> pb::Item;
    /// A `limit_wait` note with this reset.
    fn limit_wait(&mut self, resets_at_ms: u64);
    /// The chat waits at a limit (a `limit_wait` note since the turn that
    /// ended there).
    fn waits(&self) -> bool;
    /// An `exit` note ended the process, after its events were made: the
    /// open turn is the newest turn that ended, and no turn is open.
    fn process_ended(&mut self);

    /// The ID of the open turn. Empty with no open turn.
    fn turn_id(&self) -> String {
        self.turn().map(|turn| turn.turn_id.to_string()).unwrap_or_default()
    }

    /// A turn is open.
    fn turn_open(&self) -> bool {
        self.turn().is_some()
    }

    /// A request of the open turn waits for the owner. `item_id` is the item
    /// of its tool call, empty for an engine question. With no open turn,
    /// nothing changes.
    fn add_approval(&mut self, request_id: &str, item_id: &str) {
        if let Some(approvals) = self.approvals_mut() {
            approvals.insert(request_id.to_string(), Self::Approval::of_item(item_id));
        }
    }

    /// Takes a pending approval of the open turn out. The answer is the
    /// item ID of its tool call; `None` when it was not pending.
    fn take_approval(&mut self, request_id: &str) -> Option<String> {
        self.approvals_mut()?.remove(request_id).map(Pending::item_id)
    }

    /// The request IDs of the pending approvals of the open turn, in order.
    fn approvals(&self) -> Vec<String> {
        self.turn().map(|turn| turn.approvals.keys().cloned().collect()).unwrap_or_default()
    }

    /// The item IDs of the tool calls of the open turn with no result, in order.
    fn open_calls(&self) -> Vec<String> {
        self.turn().map(|turn| turn.calls.keys().cloned().collect()).unwrap_or_default()
    }
}

/// The events of a note, in their order, each bounded by `bound`. `None`
/// for an object with no text `bastion`: the decoder says what it is. A
/// note of a kind that no row names is `raw` with `bastion/<kind>`.
pub fn push(state: &mut impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Option<Events> {
    let kind = crate::notes::kind(obj)?;
    let mut events = match kind {
        "prompt" => note_prompt(state, obj, ts_ms, raw_ref),
        "turn" => note_turn(state, obj, ts_ms, raw_ref),
        "cancel" => note_cancel(state, obj, ts_ms, raw_ref),
        "steer" => note_steer(state, obj, ts_ms, raw_ref),
        "process" => note_process(state, ts_ms, raw_ref),
        "notice" => note_notice(state, obj, ts_ms, raw_ref),
        "approval" => note_approval(state, obj, ts_ms, raw_ref),
        "checkpoint" => note_checkpoint(state, obj, ts_ms, raw_ref),
        "restore" => note_restore(state, obj, ts_ms, raw_ref),
        "exit" => note_exit(state, obj, ts_ms, raw_ref),
        "account" => note_account(state, obj, ts_ms, raw_ref),
        "limit_wait" => note_limit_wait(state, obj, ts_ms, raw_ref),
        "hub_approval" => note_hub_approval(state, obj, ts_ms, raw_ref),
        "nested_run" => note_nested_run(state, obj, ts_ms, raw_ref),
        other => vec![raw_event(ts_ms, &format!("bastion/{other}"), raw_ref)],
    };
    events.iter_mut().for_each(bound);
    Some(events)
}

fn note_prompt(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let prompt_id = get_str(obj, "prompt_id").to_string();
    let blocks = notes::blocks_of(obj.get("blocks").unwrap_or(&Value::Null));
    let (preview, cut) = cut_blocks(&blocks, PROMPT_PREVIEW_MAX_BYTES);
    vec![make(
        ts_ms,
        &state.turn_id(),
        "",
        raw_ref,
        Body::Prompt(pb::PromptEvent {
            prompt_id,
            state: pb::PromptState::Accepted as i32,
            blocks: preview,
            cut,
            author: notes::author_of(obj).to_string(),
        }),
    )]
}

fn note_turn(state: &mut impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let turn_id = get_str(obj, "turn_id").to_string();
    let prompt_id = get_str(obj, "prompt_id").to_string();
    let blocks = notes::blocks_of(obj.get("blocks").unwrap_or(&Value::Null));
    state.open_turn(&turn_id, &prompt_id);
    let (item_blocks, text_cut) = cut_blocks(&blocks, ITEM_TEXT_EVENT_MAX_BYTES);
    let item = pb::Item {
        item_id: format!("prompt-{prompt_id}"),
        kind: pb::ItemKind::UserMessage as i32,
        blocks: item_blocks,
        text_cut,
        ..Default::default()
    };
    vec![
        make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::TurnStarted(pb::TurnStarted {
                prompt_id: prompt_id.clone(),
            }),
        ),
        make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::Prompt(pb::PromptEvent {
                prompt_id: prompt_id.clone(),
                state: pb::PromptState::Delivered as i32,
                blocks: Vec::new(),
                cut: false,
                // Part 30: with the item of the prompt, so a reader that
                // starts at this turn knows who wrote it.
                author: notes::author_of(obj).to_string(),
            }),
        ),
        item_completed(ts_ms, &turn_id, raw_ref, item),
        session_state(ts_ms, &turn_id, raw_ref, pb::SessionState::Running),
    ]
}

/// CONTRACTS-3.md 18.5 rule 3: `turn` with no `turn_started` and no
/// `session_state`, in the turn that is open.
fn note_steer(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let turn_id = state.turn_id();
    let prompt_id = get_str(obj, "prompt_id").to_string();
    let blocks = notes::blocks_of(obj.get("blocks").unwrap_or(&Value::Null));
    let (item_blocks, text_cut) = cut_blocks(&blocks, ITEM_TEXT_EVENT_MAX_BYTES);
    let item = pb::Item {
        item_id: format!("prompt-{prompt_id}"),
        kind: pb::ItemKind::UserMessage as i32,
        blocks: item_blocks,
        text_cut,
        ..Default::default()
    };
    vec![
        make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::Prompt(pb::PromptEvent {
                prompt_id,
                state: pb::PromptState::Delivered as i32,
                blocks: Vec::new(),
                cut: false,
                // Part 30: a steered prompt names its author as a turn's does.
                author: notes::author_of(obj).to_string(),
            }),
        ),
        item_completed(ts_ms, &turn_id, raw_ref, item),
    ]
}

fn note_cancel(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let prompt_id = get_str(obj, "prompt_id").to_string();
    vec![make(
        ts_ms,
        &state.turn_id(),
        "",
        raw_ref,
        Body::Prompt(pb::PromptEvent {
            prompt_id,
            state: pb::PromptState::Cancelled as i32,
            blocks: Vec::new(),
            cut: false,
            author: String::new(),
        }),
    )]
}

fn note_process(state: &mut impl NoteState, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    state.process_started();
    vec![session_state(ts_ms, "", raw_ref, pb::SessionState::Starting)]
}

fn note_notice(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let notice = pb::Notice {
        level: notes::level_of(get_str(obj, "level")) as i32,
        text: get_str(obj, "text").to_string(),
        // A note of part 3 has neither: both stay empty.
        action: get_str(obj, "action").to_string(),
        subject: get_str(obj, "subject").to_string(),
    };
    vec![make(ts_ms, &state.turn_id(), "", raw_ref, Body::Notice(notice))]
}

/// The chat goes on under another account (CONTRACTS-6.md 9.1), or goes
/// back to an account whose limit reset (9.3).
fn note_account(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let to = get_str(obj, "to");
    let text = match get_str(obj, "by") {
        "back" => format!("Back on account {to}: its limit reset"),
        _ => format!("Now on account {to}"),
    };
    vec![notice(ts_ms, &state.turn_id(), raw_ref, pb::NoticeLevel::Info, text)]
}

/// The chat waits at a limit of its account (CONTRACTS-6.md 9.2).
fn note_limit_wait(state: &mut impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    state.limit_wait(get_u64(obj, "resets_at_ms").unwrap_or(0));
    vec![session_state(ts_ms, &state.turn_id(), raw_ref, pb::SessionState::LimitWait)]
}

/// An engine question (CONTRACTS-4.md 9 rule 2): no item, and the chat
/// waits for the owner. The engine asks only in an open turn; a note with no
/// open turn changes no session state, so an idle chat never shows as
/// waiting. A note with `"once":true` is the question of a tool of Chief
/// that cannot be undone (CONTRACTS-30.md 5.2): it has no `ALLOW_ALWAYS`.
fn note_hub_approval(state: &mut impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let turn_id = state.turn_id();
    let request_id = get_str(obj, "request_id").to_string();
    let (input_json, input_cut) = input_json_of(obj.get("input").unwrap_or(&Value::Null));
    let options = match obj.get("once").and_then(Value::as_bool) {
        Some(true) => vec![pb::ApprovalOption::AllowOnce as i32, pb::ApprovalOption::Deny as i32],
        _ => vec![
            pb::ApprovalOption::AllowOnce as i32,
            pb::ApprovalOption::AllowAlways as i32,
            pb::ApprovalOption::Deny as i32,
        ],
    };
    let mut events = vec![make(
        ts_ms,
        &turn_id,
        "",
        raw_ref,
        Body::ApprovalRequested(pb::ApprovalRequested {
            request_id: request_id.clone(),
            tool_name: get_str(obj, "tool_name").to_string(),
            title: get_str(obj, "title").to_string(),
            description: get_str(obj, "description").to_string(),
            input_json,
            input_cut,
            options,
            server: get_str(obj, "server").to_string(),
            ..Default::default()
        }),
    )];
    if state.turn_open() {
        state.add_approval(&request_id, "");
        events.push(session_state(ts_ms, &turn_id, raw_ref, pb::SessionState::RequiresAction));
    }
    events
}

/// A nested run started (CONTRACTS-4.md 13.2 rule 6).
fn note_nested_run(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    vec![make(
        ts_ms,
        &state.turn_id(),
        "",
        raw_ref,
        Body::NestedRun(pb::NestedRun {
            chat_id: get_str(obj, "chat_id").to_string(),
            agent: get_str(obj, "agent").to_string(),
            model: get_str(obj, "model").to_string(),
            title: get_str(obj, "title").to_string(),
        }),
    )]
}

fn note_approval(state: &mut impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let request_id = get_str(obj, "request_id").to_string();
    let outcome = notes::outcome_of(get_str(obj, "outcome"));
    let by = notes::by_of(get_str(obj, "by"));
    let turn_id = state.turn_id();
    let mut events = vec![resolved(ts_ms, &turn_id, raw_ref, request_id.clone(), outcome, by)];
    if let Some(item_id) = state.take_approval(&request_id) {
        // An engine question (CONTRACTS-4.md section 9) has no item.
        if matches!(outcome, pb::ApprovalOutcome::Deny) && !item_id.is_empty() {
            state.deny_call(&item_id);
        }
        if matches!(outcome, pb::ApprovalOutcome::AllowOnce | pb::ApprovalOutcome::AllowSession) && !item_id.is_empty() {
            let item = state.call_item(&item_id, pb::ToolStatus::Running);
            events.push(item_updated(ts_ms, &turn_id, raw_ref, item));
        }
        events.extend(running_again(state, ts_ms, &turn_id, raw_ref));
    }
    events
}

fn note_checkpoint(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let checkpoint = pb::CheckpointEvent {
        n: count_u32(obj, "n"),
        kind: notes::kind_of(get_str(obj, "kind")) as i32,
        restored: false,
        saved_as: 0,
    };
    vec![make(ts_ms, &state.turn_id(), "", raw_ref, Body::Checkpoint(checkpoint))]
}

fn note_restore(state: &impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let checkpoint = pb::CheckpointEvent {
        n: count_u32(obj, "n"),
        kind: pb::CheckpointKind::Unspecified as i32,
        restored: true,
        saved_as: count_u32(obj, "saved_as"),
    };
    vec![make(ts_ms, &state.turn_id(), "", raw_ref, Body::Checkpoint(checkpoint))]
}

fn note_exit(state: &mut impl NoteState, obj: &Value, ts_ms: u64, raw_ref: Option<pb::RecordRef>) -> Events {
    let turn_id = state.turn_id();
    let mut events = Vec::new();
    for request_id in state.approvals() {
        let expired = pb::ApprovalOutcome::Expired;
        events.push(resolved(ts_ms, &turn_id, raw_ref, request_id, expired, pb::ApprovalBy::ProcessEnd));
    }
    for item_id in state.open_calls() {
        let item = state.call_item(&item_id, pb::ToolStatus::Cancelled);
        events.push(item_completed(ts_ms, &turn_id, raw_ref, item));
    }
    if state.turn_open() {
        events.push(make(
            ts_ms,
            &turn_id,
            "",
            raw_ref,
            Body::TurnCompleted(pb::TurnCompleted {
                status: pb::TurnStatus::Failed as i32,
                error_category: "process_exit".to_string(),
                error_message: String::new(),
                duration_ms: None,
                num_turns: None,
                limit: false,
            }),
        ));
    }
    events.push(make(
        ts_ms,
        &turn_id,
        "",
        raw_ref,
        Body::SessionExited(pb::SessionExited {
            code: obj.get("code").and_then(Value::as_i64).and_then(|value| i32::try_from(value).ok()),
            signal: get_str(obj, "signal").to_string(),
            reason: get_str(obj, "reason").to_string(),
        }),
    ));
    // A chat that waits at a limit still waits with no process: the owner's
    // choice comes after the stop of a change of account, and after an idle
    // stop (CONTRACTS-6.md 9.2).
    let after = match state.waits() {
        true => pb::SessionState::LimitWait,
        false => pb::SessionState::Exited,
    };
    events.push(session_state(ts_ms, &turn_id, raw_ref, after));
    state.process_ended();
    events
}

// ------------------------------------------------------------ helpers

pub(crate) fn make(ts_ms: u64, turn_id: &str, item_id: &str, raw_ref: Option<pb::RecordRef>, body: Body) -> pb::AgentEvent {
    pb::AgentEvent {
        seq: 0,
        ts_ms,
        turn_id: turn_id.to_string(),
        item_id: item_id.to_string(),
        raw_ref,
        body: Some(body),
    }
}

pub(crate) fn raw_event(ts_ms: u64, native_type: &str, raw_ref: Option<pb::RecordRef>) -> pb::AgentEvent {
    make(
        ts_ms,
        "",
        "",
        raw_ref,
        Body::Raw(pb::RawEvent {
            native_type: native_type.to_string(),
        }),
    )
}

pub(crate) fn get_str<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

pub(crate) fn get_u64(value: &Value, key: &str) -> Option<u64> {
    value.get(key).and_then(Value::as_u64)
}

fn count_u32(value: &Value, key: &str) -> u32 {
    value
        .get(key)
        .and_then(Value::as_u64)
        .and_then(|number| u32::try_from(number).ok())
        .unwrap_or(0)
}

/// The input of a tool call as JSON, or `CUT_INPUT` when it is longer than
/// `TOOL_INPUT_EVENT_MAX_BYTES`. True when it was cut.
pub(crate) fn input_json_of(input: &Value) -> (String, bool) {
    let text = serde_json::to_string(input).unwrap_or_default();
    if text.len() > TOOL_INPUT_EVENT_MAX_BYTES {
        (CUT_INPUT.to_string(), true)
    } else {
        (text, false)
    }
}

/// A cut text ends at a character border at or below `max` bytes.
pub(crate) fn cut_text(text: &str, max: usize) -> (String, bool) {
    let head = text::head(text, max);
    (head.to_string(), head.len() < text.len())
}

/// Each text block cut at `max` bytes, and true when one was cut. Other
/// blocks are kept as they are.
fn cut_blocks(blocks: &[pb::PromptBlock], max: usize) -> (Vec<pb::PromptBlock>, bool) {
    let mut cut = false;
    let kept = blocks
        .iter()
        .map(|block| match &block.block {
            Some(pb::prompt_block::Block::Text(text)) => {
                let (text, was_cut) = cut_text(text, max);
                cut |= was_cut;
                pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text(text)),
                }
            }
            other => pb::PromptBlock { block: other.clone() },
        })
        .collect();
    (kept, cut)
}

/// An ID, a name, a model, a status or a path: `EVENT_NAME_MAX_BYTES`.
fn bound_name(name: &mut String) {
    shorten(name, EVENT_NAME_MAX_BYTES);
}

/// A title: `TOOL_TITLE_MAX` characters.
fn bound_title(title: &mut String) {
    if let Some((end, _)) = title.char_indices().nth(TOOL_TITLE_MAX) {
        title.truncate(end);
    }
}

/// The blocks of one message: at most `EVENT_LIST_MAX` of them, and all
/// together at most `ITEM_BLOCKS_EVENT_MAX_BYTES`. A block that passes the
/// total is cut, and the blocks after it are left out. True when something
/// was cut or left out.
fn bound_blocks(blocks: &mut Vec<pb::PromptBlock>) -> bool {
    let mut left = ITEM_BLOCKS_EVENT_MAX_BYTES;
    let mut cut = false;
    let mut kept = 0;
    for block in blocks.iter_mut().take(EVENT_LIST_MAX) {
        if left == 0 {
            break;
        }
        left -= match &mut block.block {
            Some(pb::prompt_block::Block::Text(text)) => {
                cut |= shorten(text, left);
                text.len()
            }
            Some(pb::prompt_block::Block::Attachment(attachment)) => {
                bound_name(&mut attachment.path);
                bound_name(&mut attachment.media_type);
                (attachment.path.len() + attachment.media_type.len()).min(left)
            }
            None => 0,
        };
        kept += 1;
    }
    cut |= kept < blocks.len();
    blocks.truncate(kept);
    cut
}

fn bound_item(item: &mut pb::Item) {
    for name in [&mut item.item_id, &mut item.model, &mut item.name, &mut item.parent_item_id] {
        bound_name(name);
    }
    bound_title(&mut item.title);
    item.text_cut |= shorten(&mut item.text, ITEM_TEXT_EVENT_MAX_BYTES);
    item.output_cut |= shorten(&mut item.output, TOOL_OUTPUT_EVENT_MAX_BYTES);
    if item.input_json.len() > TOOL_INPUT_EVENT_MAX_BYTES {
        item.input_json = CUT_INPUT.to_string();
        item.input_cut = true;
    }
    item.text_cut |= bound_blocks(&mut item.blocks);
}

/// CONTRACTS-3.md 5.6: an encoded `SessionEvent` is at most
/// `SESSION_EVENT_MAX_BYTES`, whatever the agent prints. The long texts
/// are cut where they are made. This is the last step for every event of
/// every decoder: it cuts every other field that a frame or a note fills,
/// and every list. The start is kept. It is in the decoder, so that the
/// live chat and the chat that is read again are the same.
pub fn bound(event: &mut pb::AgentEvent) {
    bound_name(&mut event.turn_id);
    bound_name(&mut event.item_id);
    match &mut event.body {
        Some(Body::SessionStarted(started)) => {
            for name in [
                &mut started.native_session_id,
                &mut started.agent_version,
                &mut started.model,
                &mut started.permission_mode,
            ] {
                bound_name(name);
            }
            for list in [&mut started.tools, &mut started.commands, &mut started.capabilities] {
                list.truncate(EVENT_LIST_MAX);
                list.iter_mut().for_each(bound_name);
            }
        }
        Some(Body::TurnStarted(started)) => bound_name(&mut started.prompt_id),
        Some(Body::Prompt(prompt)) => {
            bound_name(&mut prompt.prompt_id);
            bound_name(&mut prompt.author);
            prompt.cut |= bound_blocks(&mut prompt.blocks);
        }
        Some(Body::ItemStarted(pb::ItemStarted { item: Some(item) }))
        | Some(Body::ItemUpdated(pb::ItemUpdated { item: Some(item) }))
        | Some(Body::ItemCompleted(pb::ItemCompleted { item: Some(item) })) => bound_item(item),
        // The client drops the deltas that follow (their offset does not
        // fit), and the item waits for its `item_completed` (5.5).
        Some(Body::ItemDelta(delta)) => {
            shorten(&mut delta.text, ITEM_TEXT_EVENT_MAX_BYTES);
        }
        Some(Body::ApprovalRequested(requested)) => {
            bound_name(&mut requested.request_id);
            bound_name(&mut requested.tool_name);
            bound_title(&mut requested.title);
            bound_name(&mut requested.server);
            shorten(&mut requested.description, EVENT_TEXT_MAX_BYTES);
        }
        Some(Body::ApprovalResolved(resolved)) => bound_name(&mut resolved.request_id),
        Some(Body::UsageUpdated(usage)) => {
            bound_name(&mut usage.model);
            usage.turn.truncate(EVENT_LIST_MAX);
            usage.turn.iter_mut().for_each(|entry| bound_name(&mut entry.model));
        }
        Some(Body::RatelimitUpdated(limits)) => {
            bound_name(&mut limits.source);
            limits.windows.truncate(EVENT_LIST_MAX);
            for window in &mut limits.windows {
                bound_name(&mut window.id);
                bound_name(&mut window.status);
            }
        }
        Some(Body::Notice(notice)) => {
            shorten(&mut notice.text, EVENT_TEXT_MAX_BYTES);
        }
        // CONTRACTS-12.md 2.2 to 2.4: the six steps and their children.
        Some(Body::StartSteps(start)) => {
            bound_name(&mut start.start_id);
            start.steps.truncate(EVENT_LIST_MAX);
            for step in &mut start.steps {
                bound_name(&mut step.id);
                bound_name(&mut step.detail);
                step.children.truncate(START_CHILDREN_MAX);
                for child in &mut step.children {
                    shorten(&mut child.name, START_CHILD_TEXT_MAX_BYTES);
                    bound_name(&mut child.status);
                    shorten(&mut child.detail, START_CHILD_TEXT_MAX_BYTES);
                }
            }
        }
        Some(Body::TurnCompleted(completed)) => {
            bound_name(&mut completed.error_category);
            shorten(&mut completed.error_message, EVENT_TEXT_MAX_BYTES);
        }
        Some(Body::SessionExited(exited)) => {
            bound_name(&mut exited.signal);
            bound_name(&mut exited.reason);
        }
        Some(Body::Raw(raw)) => bound_name(&mut raw.native_type),
        Some(Body::ApiRetry(retry)) => {
            shorten(&mut retry.error, EVENT_TEXT_MAX_BYTES);
            shorten(&mut retry.message, EVENT_TEXT_MAX_BYTES);
        }
        Some(Body::NestedRun(run)) => {
            bound_name(&mut run.chat_id);
            bound_name(&mut run.agent);
            bound_name(&mut run.model);
            bound_title(&mut run.title);
        }
        Some(Body::ItemStarted(_))
        | Some(Body::ItemUpdated(_))
        | Some(Body::ItemCompleted(_))
        | Some(Body::SessionState(_))
        | Some(Body::Checkpoint(_))
        | None => {}
    }
}
