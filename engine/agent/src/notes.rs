//! The lead's. The notes of the engine: the payload of a journal record with
//! the source `Engine` (CONTRACTS-3.md section 4).
//!
//! A note is one JSON object. Its key `bastion` names the kind. The session
//! manager makes every note with a function of this file, and a decoder reads
//! the same keys, so the exact form is written in one place only.
//!
//! The words of the schema are lower case in a note: an outcome is
//! `allow_once`, `allow_session`, `deny`, `expired`, `cancelled`,
//! `deny_and_stop` (CONTRACTS-5.md 9.1 rule 5) or `allow_always`; who
//! answered is `user`, `agent` or `process_end`; a checkpoint kind is
//! `before_prompt`, `turn_end`, `before_restore` or `before_archive`; the
//! level of a notice is `info`, `warning` or `error`. A block of a prompt is
//! `{"type":"text","text":…}` or
//! `{"type":"attachment","path":…,"media_type":…}`: a note never holds a
//! picture.

use bastion_protocol::pb;
use serde_json::{Value, json};

fn bytes(note: Value) -> Vec<u8> {
    note.to_string().into_bytes()
}

/// The kind of a note: its key `bastion`, or the key of the old name in a
/// journal written before the rename to Bastion (28 Nov 2026). A journal is
/// kept for ever, so this reader stays when the files of the move go. The old
/// name is spelled in parts, as in those files.
pub fn kind(note: &Value) -> Option<&str> {
    note.get("bastion")
        .or_else(|| note.get(concat!("pit", "wall")))
        .and_then(Value::as_str)
}

/// `send_prompt` was accepted.
pub fn prompt(prompt_id: &str, blocks: &[pb::PromptBlock]) -> Vec<u8> {
    prompt_by(prompt_id, blocks, "")
}

/// `prompt`, with who wrote it (CONTRACTS-30.md 2.1): `chief` or `bastion`
/// in the key `author`. A prompt of the owner (an empty author) has no such
/// key: its note is the note of before part 30, byte for byte.
pub fn prompt_by(prompt_id: &str, blocks: &[pb::PromptBlock], author: &str) -> Vec<u8> {
    let mut note = json!({ "bastion": "prompt", "prompt_id": prompt_id, "blocks": blocks_value(blocks) });
    if !author.is_empty() {
        note["author"] = json!(author);
    }
    bytes(note)
}

/// Written just before the engine writes the user frame of that prompt.
pub fn turn(turn_id: &str, prompt_id: &str, blocks: &[pb::PromptBlock]) -> Vec<u8> {
    turn_by(turn_id, prompt_id, blocks, "")
}

/// `turn`, with who wrote its prompt, by the rule of `prompt_by`.
pub fn turn_by(turn_id: &str, prompt_id: &str, blocks: &[pb::PromptBlock], author: &str) -> Vec<u8> {
    let mut note = json!({
        "bastion": "turn",
        "turn_id": turn_id,
        "prompt_id": prompt_id,
        "blocks": blocks_value(blocks),
    });
    if !author.is_empty() {
        note["author"] = json!(author);
    }
    bytes(note)
}

/// Who wrote the prompt of a `prompt` or a `turn` note: its key `author`.
/// Empty for the owner, and for every note of before part 30.
pub fn author_of(note: &Value) -> &str {
    note.get("author").and_then(Value::as_str).unwrap_or("")
}

/// A prompt goes into the turn that runs (CONTRACTS-3.md 18.5): just
/// before its user frame, or when Codex accepted its `turn/steer`. With
/// who wrote it, by the rule of `prompt_by` (CONTRACTS-30.md 2.1).
pub fn steer(turn_id: &str, prompt_id: &str, blocks: &[pb::PromptBlock], author: &str) -> Vec<u8> {
    let mut note = json!({
        "bastion": "steer",
        "turn_id": turn_id,
        "prompt_id": prompt_id,
        "blocks": blocks_value(blocks),
    });
    if !author.is_empty() {
        note["author"] = json!(author);
    }
    bytes(note)
}

/// An agent process started.
pub fn process(pid: u32, version: &str, resume: bool, account: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "process", "pid": pid, "version": version, "resume": resume, "account": account }))
}

/// `process`, with the host that runs it: the notice of a login that
/// failed names it (CONTRACTS-12.md 7.1).
pub fn process_on_host(pid: u32, version: &str, resume: bool, account: &str, host: &str) -> Vec<u8> {
    bytes(json!({
        "bastion": "process",
        "pid": pid,
        "version": version,
        "resume": resume,
        "account": account,
        "host": host,
    }))
}

/// The agent process ended. `reason` is `stopped`, `crashed`, `idle` or
/// `engine_stop`.
pub fn exit(code: Option<i32>, signal: Option<&str>, reason: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "exit", "code": code, "signal": signal, "reason": reason }))
}

/// The owner answered an approval. Written just before the engine writes
/// its answer to the agent.
pub fn approval(request_id: &str, outcome: pb::ApprovalOutcome, by: pb::ApprovalBy) -> Vec<u8> {
    bytes(json!({
        "bastion": "approval",
        "request_id": request_id,
        "outcome": outcome_name(outcome),
        "by": by_name(by),
    }))
}

/// A prompt left the queue before a turn.
pub fn cancel(prompt_id: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "cancel", "prompt_id": prompt_id }))
}

/// A checkpoint was made or found. `turn_id` is empty for a checkpoint of no turn.
pub fn checkpoint(n: u32, kind: pb::CheckpointKind, turn_id: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "checkpoint", "n": n, "kind": kind_name(kind), "turn_id": turn_id }))
}

/// The files were restored to checkpoint `n`. `saved_as` is the number of
/// the `BEFORE_RESTORE` checkpoint that holds the files as they were.
pub fn restore(n: u32, saved_as: u32) -> Vec<u8> {
    bytes(json!({ "bastion": "restore", "n": n, "saved_as": saved_as }))
}

/// The engine has something to say in the chat: a process that did not
/// start, a checkpoint that failed.
pub fn notice(level: pb::NoticeLevel, text: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "notice", "level": level_name(level), "text": text }))
}

/// A notice with the button that the app shows under it, and what the
/// button is about (CONTRACTS-5.md 18.6 and section 22: the note `notice`
/// gets `action` and `subject`). `action` is a word of 18.6; `subject` is a
/// path relative to the folder of the workspace, or empty.
pub fn notice_action(level: pb::NoticeLevel, text: &str, action: &str, subject: &str) -> Vec<u8> {
    bytes(json!({
        "bastion": "notice",
        "level": level_name(level),
        "text": text,
        "action": action,
        "subject": subject,
    }))
}

/// The chat goes on under another account, before the next start of a
/// process (CONTRACTS-6.md 9.1). `by` is `user`, `limit`, or `back` when
/// the chat goes back to the first account after its reset (9.3).
pub fn account(from: &str, to: &str, by: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "account", "from": from, "to": to, "by": by }))
}

/// A turn ended at a usage limit and the chat waits (CONTRACTS-6.md 9.2).
/// `resets_at_ms`: the earliest reset of a full window of the account of
/// the chat, or 0 when it is not known.
pub fn limit_wait(resets_at_ms: u64) -> Vec<u8> {
    bytes(json!({ "bastion": "limit_wait", "resets_at_ms": resets_at_ms }))
}

/// The engine asks the owner before an outside tool or `run_agent` runs
/// (CONTRACTS-4.md section 9 rule 2): `{"bastion":"hub_approval","request_id":…,
/// "tool_name":…,"title":…,"description":…,"input":…,"server":…}`. `request_id`
/// is `hub-<UUID v4>`, `tool_name` `mcp__bastion__<hub name>`, `server` the
/// server name or `bastion` for `run_agent`. The decoder makes
/// `approval_requested` from it with the options `ALLOW_ONCE`, `ALLOW_ALWAYS`
/// and `DENY`.
pub fn hub_approval(request_id: &str, tool_name: &str, title: &str, description: &str, input: &Value, server: &str) -> Vec<u8> {
    bytes(json!({
        "bastion": "hub_approval",
        "request_id": request_id,
        "tool_name": tool_name,
        "title": title,
        "description": description,
        "input": input,
        "server": server,
    }))
}

/// Part 30 (CONTRACTS-30.md 5.2): the engine asks the owner before a tool of
/// Chief that cannot be undone runs (`open_pull_request`, `push_branch`,
/// `merge_pull_request`, `archive_workspace`). The note of `hub_approval`,
/// with `"once":true`: the decoder then offers `ALLOW_ONCE` and `DENY`
/// only, never `ALLOW_ALWAYS`. `title` names the tool for the owner and
/// `description` says the whole of what will happen.
pub fn hub_approval_once(request_id: &str, tool_name: &str, title: &str, description: &str, input: &Value, server: &str) -> Vec<u8> {
    bytes(json!({
        "bastion": "hub_approval",
        "request_id": request_id,
        "tool_name": tool_name,
        "title": title,
        "description": description,
        "input": input,
        "server": server,
        "once": true,
    }))
}

/// A `run_agent` call of this chat made a nested chat (CONTRACTS-4.md 13.2
/// rule 6): `{"bastion":"nested_run","chat_id":…,"agent":…,"model":…,"title":…}`.
/// The decoder makes the event `nested_run` from it.
pub fn nested_run(chat_id: &str, agent: &str, model: &str, title: &str) -> Vec<u8> {
    bytes(json!({ "bastion": "nested_run", "chat_id": chat_id, "agent": agent, "model": model, "title": title }))
}

/// A start of a chat ended (CONTRACTS-12.md 2.3): its final steps, as
/// proto3 JSON with the field names of the proto. A 64-bit number is a
/// decimal text, a state is the name of its value, an `optional` field
/// that is not set is left out.
pub fn start_steps(start: &pb::StartSteps) -> Vec<u8> {
    let steps: Vec<Value> = start
        .steps
        .iter()
        .map(|step| {
            let children: Vec<Value> = step
                .children
                .iter()
                .map(|child| {
                    let mut value = json!({ "name": child.name, "status": child.status, "detail": child.detail });
                    if let Some(ms) = child.duration_ms {
                        value["duration_ms"] = json!(ms.to_string());
                    }
                    value
                })
                .collect();
            let mut value = json!({
                "id": step.id,
                "state": step.state().as_str_name(),
                "offset_ms": step.offset_ms.to_string(),
                "detail": step.detail,
                "children": children,
            });
            if let Some(ms) = step.duration_ms {
                value["duration_ms"] = json!(ms.to_string());
            }
            value
        })
        .collect();
    let mut note = json!({
        "bastion": "start_steps",
        "start_id": start.start_id,
        "started_ms": start.started_ms.to_string(),
        "steps": steps,
        "done": start.done,
        "mcp_connected": start.mcp_connected,
        "mcp_needs_auth": start.mcp_needs_auth,
        "mcp_failed": start.mcp_failed,
        "mcp_other": start.mcp_other,
    });
    if let Some(ms) = start.total_ms {
        note["total_ms"] = json!(ms.to_string());
    }
    bytes(note)
}

/// The steps of a `start_steps` note. A key that is missing or of another
/// form is empty, 0 or not set (a number is taken as a text or as a JSON
/// number, a state as its name or its number): this never fails, because a
/// decoder never fails.
pub fn start_steps_of(note: &Value) -> pb::StartSteps {
    let text = |value: &Value, key: &str| value.get(key).and_then(Value::as_str).unwrap_or_default().to_string();
    let number = |value: &Value, key: &str| match value.get(key) {
        Some(Value::String(text)) => text.parse::<u64>().ok(),
        Some(other) => other.as_u64(),
        None => None,
    };
    let count = |key: &str| number(note, key).and_then(|n| u32::try_from(n).ok()).unwrap_or(0);
    let list = |value: &Value, key: &str| value.get(key).and_then(Value::as_array).cloned().unwrap_or_default();
    let steps = list(note, "steps")
        .iter()
        .map(|step| {
            let state = match step.get("state") {
                Some(Value::String(name)) => pb::StartStepState::from_str_name(name).unwrap_or_default(),
                Some(other) => other
                    .as_i64()
                    .and_then(|n| i32::try_from(n).ok())
                    .and_then(|n| pb::StartStepState::try_from(n).ok())
                    .unwrap_or_default(),
                None => pb::StartStepState::Unspecified,
            };
            pb::StartStep {
                id: text(step, "id"),
                state: state as i32,
                offset_ms: number(step, "offset_ms").unwrap_or(0),
                duration_ms: number(step, "duration_ms"),
                detail: text(step, "detail"),
                children: list(step, "children")
                    .iter()
                    .map(|child| pb::StartStepChild {
                        name: text(child, "name"),
                        status: text(child, "status"),
                        duration_ms: number(child, "duration_ms"),
                        detail: text(child, "detail"),
                    })
                    .collect(),
            }
        })
        .collect();
    pb::StartSteps {
        start_id: text(note, "start_id"),
        started_ms: number(note, "started_ms").unwrap_or(0),
        steps,
        done: note.get("done").and_then(Value::as_bool).unwrap_or(false),
        total_ms: number(note, "total_ms"),
        mcp_connected: count("mcp_connected"),
        mcp_needs_auth: count("mcp_needs_auth"),
        mcp_failed: count("mcp_failed"),
        mcp_other: count("mcp_other"),
    }
}

/// Empty for `Unspecified`.
pub fn level_name(level: pb::NoticeLevel) -> &'static str {
    match level {
        pb::NoticeLevel::Unspecified => "",
        pb::NoticeLevel::Info => "info",
        pb::NoticeLevel::Warning => "warning",
        pb::NoticeLevel::Error => "error",
    }
}

/// `Unspecified` for any other text.
pub fn level_of(name: &str) -> pb::NoticeLevel {
    match name {
        "info" => pb::NoticeLevel::Info,
        "warning" => pb::NoticeLevel::Warning,
        "error" => pb::NoticeLevel::Error,
        _ => pb::NoticeLevel::Unspecified,
    }
}

/// The word of an outcome in a note, and in the column `tool_call.approval`.
/// Empty for `Unspecified`.
pub fn outcome_name(outcome: pb::ApprovalOutcome) -> &'static str {
    match outcome {
        pb::ApprovalOutcome::Unspecified => "",
        pb::ApprovalOutcome::AllowOnce => "allow_once",
        pb::ApprovalOutcome::AllowSession => "allow_session",
        pb::ApprovalOutcome::Deny => "deny",
        pb::ApprovalOutcome::Expired => "expired",
        pb::ApprovalOutcome::Cancelled => "cancelled",
        pb::ApprovalOutcome::DenyAndStop => "deny_and_stop",
        pb::ApprovalOutcome::AllowAlways => "allow_always",
    }
}

/// The outcome of a word. `Unspecified` for any other text.
pub fn outcome_of(name: &str) -> pb::ApprovalOutcome {
    match name {
        "allow_once" => pb::ApprovalOutcome::AllowOnce,
        "allow_session" => pb::ApprovalOutcome::AllowSession,
        "deny" => pb::ApprovalOutcome::Deny,
        "expired" => pb::ApprovalOutcome::Expired,
        "cancelled" => pb::ApprovalOutcome::Cancelled,
        "deny_and_stop" => pb::ApprovalOutcome::DenyAndStop,
        "allow_always" => pb::ApprovalOutcome::AllowAlways,
        _ => pb::ApprovalOutcome::Unspecified,
    }
}

/// Empty for `Unspecified`.
pub fn by_name(by: pb::ApprovalBy) -> &'static str {
    match by {
        pb::ApprovalBy::Unspecified => "",
        pb::ApprovalBy::User => "user",
        pb::ApprovalBy::Agent => "agent",
        pb::ApprovalBy::ProcessEnd => "process_end",
        pb::ApprovalBy::TimeLimit => "time_limit",
    }
}

/// `Unspecified` for any other text.
pub fn by_of(name: &str) -> pb::ApprovalBy {
    match name {
        "user" => pb::ApprovalBy::User,
        "agent" => pb::ApprovalBy::Agent,
        "process_end" => pb::ApprovalBy::ProcessEnd,
        "time_limit" => pb::ApprovalBy::TimeLimit,
        _ => pb::ApprovalBy::Unspecified,
    }
}

/// Empty for `Unspecified`.
pub fn kind_name(kind: pb::CheckpointKind) -> &'static str {
    match kind {
        pb::CheckpointKind::Unspecified => "",
        pb::CheckpointKind::BeforePrompt => "before_prompt",
        pb::CheckpointKind::TurnEnd => "turn_end",
        pb::CheckpointKind::BeforeRestore => "before_restore",
        pb::CheckpointKind::BeforeArchive => "before_archive",
        // Part 8 (CONTRACTS-8.md 7.3, 7.11).
        pb::CheckpointKind::BeforeMove => "before_move",
        pb::CheckpointKind::BeforeMoveIn => "before_move_in",
    }
}

/// `Unspecified` for any other text.
pub fn kind_of(name: &str) -> pb::CheckpointKind {
    match name {
        "before_prompt" => pb::CheckpointKind::BeforePrompt,
        "turn_end" => pb::CheckpointKind::TurnEnd,
        "before_restore" => pb::CheckpointKind::BeforeRestore,
        "before_archive" => pb::CheckpointKind::BeforeArchive,
        "before_move" => pb::CheckpointKind::BeforeMove,
        "before_move_in" => pb::CheckpointKind::BeforeMoveIn,
        _ => pb::CheckpointKind::Unspecified,
    }
}

/// The blocks of a prompt as the JSON list of a `prompt` note. A block with
/// nothing in it is left out.
pub fn blocks_value(blocks: &[pb::PromptBlock]) -> Value {
    use pb::prompt_block::Block;
    let list = blocks
        .iter()
        .filter_map(|block| match &block.block {
            Some(Block::Text(text)) => Some(json!({ "type": "text", "text": text })),
            Some(Block::Attachment(attachment)) => Some(json!({
                "type": "attachment",
                "path": attachment.path,
                "media_type": attachment.media_type,
            })),
            None => None,
        })
        .collect();
    Value::Array(list)
}

/// The blocks of the key `blocks` of a `prompt` note or a `turn` note. An entry of another
/// form is left out, and a value that is no list gives no block: this never
/// fails, because a decoder never fails.
pub fn blocks_of(blocks: &Value) -> Vec<pb::PromptBlock> {
    use pb::prompt_block::Block;
    let text_of = |entry: &Value, key: &str| entry.get(key).and_then(Value::as_str).map(str::to_string);
    let Some(list) = blocks.as_array() else {
        return Vec::new();
    };
    list.iter()
        .filter_map(|entry| {
            let block = match entry.get("type").and_then(Value::as_str) {
                Some("text") => Block::Text(text_of(entry, "text")?),
                Some("attachment") => Block::Attachment(pb::Attachment {
                    path: text_of(entry, "path")?,
                    media_type: text_of(entry, "media_type").unwrap_or_default(),
                }),
                _ => return None,
            };
            Some(pb::PromptBlock { block: Some(block) })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use pb::prompt_block::Block;

    use super::*;

    fn parsed(note: Vec<u8>) -> Value {
        serde_json::from_slice(&note).expect("a note is JSON")
    }

    fn blocks() -> Vec<pb::PromptBlock> {
        vec![
            pb::PromptBlock {
                block: Some(Block::Text("Line one\nand \"two\" — é".into())),
            },
            pb::PromptBlock {
                block: Some(Block::Attachment(pb::Attachment {
                    path: ".context/attachments/7/shot.png".into(),
                    media_type: "image/png".into(),
                })),
            },
        ]
    }

    #[test]
    fn p30_each_note_has_its_kind_and_its_keys() {
        assert_eq!(
            parsed(prompt("p1", &blocks())),
            json!({
                "bastion": "prompt",
                "prompt_id": "p1",
                "blocks": [
                    { "type": "text", "text": "Line one\nand \"two\" — é" },
                    { "type": "attachment", "path": ".context/attachments/7/shot.png", "media_type": "image/png" },
                ],
            })
        );
        assert_eq!(
            parsed(turn("t1", "p1", &blocks()[..1])),
            json!({
                "bastion": "turn",
                "turn_id": "t1",
                "prompt_id": "p1",
                "blocks": [{ "type": "text", "text": "Line one\nand \"two\" — é" }],
            })
        );
        assert_eq!(
            parsed(notice(pb::NoticeLevel::Warning, "The checkpoint failed")),
            json!({ "bastion": "notice", "level": "warning", "text": "The checkpoint failed" })
        );
        assert_eq!(
            parsed(process(42, "2.1.322", true, "a")),
            json!({ "bastion": "process", "pid": 42, "version": "2.1.322", "resume": true, "account": "a" })
        );
        assert_eq!(
            parsed(exit(None, Some("SIGKILL"), "crashed")),
            json!({ "bastion": "exit", "code": null, "signal": "SIGKILL", "reason": "crashed" })
        );
        assert_eq!(
            parsed(exit(Some(0), None, "idle")),
            json!({ "bastion": "exit", "code": 0, "signal": null, "reason": "idle" })
        );
        assert_eq!(
            parsed(approval("r1", pb::ApprovalOutcome::AllowSession, pb::ApprovalBy::User)),
            json!({ "bastion": "approval", "request_id": "r1", "outcome": "allow_session", "by": "user" })
        );
        assert_eq!(parsed(cancel("p1")), json!({ "bastion": "cancel", "prompt_id": "p1" }));
        assert_eq!(
            parsed(checkpoint(3, pb::CheckpointKind::TurnEnd, "t1")),
            json!({ "bastion": "checkpoint", "n": 3, "kind": "turn_end", "turn_id": "t1" })
        );
        assert_eq!(parsed(restore(2, 4)), json!({ "bastion": "restore", "n": 2, "saved_as": 4 }));
    }

    fn start() -> pb::StartSteps {
        pb::StartSteps {
            start_id: "7b0e5a52-1c1d-4e7f-9a3b-2f4c5d6e7f80".into(),
            started_ms: 1_795_000_000_123,
            steps: vec![
                pb::StartStep {
                    id: "prepare".into(),
                    state: pb::StartStepState::Done as i32,
                    offset_ms: 0,
                    duration_ms: Some(120),
                    detail: String::new(),
                    children: Vec::new(),
                },
                pb::StartStep {
                    id: "hooks".into(),
                    state: pb::StartStepState::Failed as i32,
                    offset_ms: 400,
                    duration_ms: None,
                    detail: String::new(),
                    children: vec![pb::StartStepChild {
                        name: "stripe".into(),
                        status: "ok".into(),
                        duration_ms: Some(834),
                        detail: String::new(),
                    }],
                },
            ],
            done: true,
            total_ms: Some(52_000),
            mcp_connected: 2,
            mcp_needs_auth: 34,
            mcp_failed: 16,
            mcp_other: 1,
        }
    }

    #[test]
    fn e1201_the_note_process_names_its_host() {
        assert_eq!(
            parsed(process_on_host(42, "2.1.322", true, "b", "charlot")),
            json!({ "bastion": "process", "pid": 42, "version": "2.1.322", "resume": true, "account": "b", "host": "charlot" })
        );
    }

    #[test]
    fn e1201_the_note_start_steps_is_proto3_json_and_round_trips() {
        let note = parsed(start_steps(&start()));
        assert_eq!(note["bastion"], "start_steps");
        assert_eq!(note["started_ms"], "1795000000123", "a 64-bit number is a text");
        assert_eq!(note["total_ms"], "52000");
        assert_eq!(note["mcp_needs_auth"], 34);
        assert_eq!(note["steps"][0]["state"], "START_STEP_STATE_DONE");
        assert_eq!(note["steps"][0]["duration_ms"], "120");
        assert!(note["steps"][1].get("duration_ms").is_none(), "an optional field that is not set");
        assert_eq!(note["steps"][1]["children"][0]["duration_ms"], "834");
        assert_eq!(start_steps_of(&note), start());
        // Numbers and state numbers are read too; a wrong form is empty.
        let odd = json!({ "start_id": 5, "started_ms": 9, "steps": [{ "id": "spawn", "state": 3, "offset_ms": "x" }], "done": "yes" });
        let read = start_steps_of(&odd);
        assert_eq!((read.start_id.as_str(), read.started_ms, read.done), ("", 9, false));
        assert_eq!((read.steps[0].state(), read.steps[0].offset_ms), (pb::StartStepState::Done, 0));
        assert_eq!(start_steps_of(&json!("no object")), pb::StartSteps::default());
    }

    #[test]
    fn p30_a_note_is_one_line() {
        let note = prompt("p1", &blocks());
        assert!(!note.contains(&b'\n'));
    }

    #[test]
    fn p30_the_words_round_trip() {
        use pb::{ApprovalBy, ApprovalOutcome, CheckpointKind, NoticeLevel};
        for level in [NoticeLevel::Info, NoticeLevel::Warning, NoticeLevel::Error] {
            assert_eq!(level_of(level_name(level)), level);
        }
        assert_eq!(level_of("fatal"), NoticeLevel::Unspecified);
        for outcome in [
            ApprovalOutcome::AllowOnce,
            ApprovalOutcome::AllowSession,
            ApprovalOutcome::Deny,
            ApprovalOutcome::Expired,
            ApprovalOutcome::Cancelled,
        ] {
            assert_eq!(outcome_of(outcome_name(outcome)), outcome);
        }
        for by in [ApprovalBy::User, ApprovalBy::Agent, ApprovalBy::ProcessEnd] {
            assert_eq!(by_of(by_name(by)), by);
        }
        for kind in [CheckpointKind::BeforePrompt, CheckpointKind::TurnEnd, CheckpointKind::BeforeRestore] {
            assert_eq!(kind_of(kind_name(kind)), kind);
        }
        assert_eq!(outcome_of("ALLOW_ONCE"), ApprovalOutcome::Unspecified);
        assert_eq!(by_of(""), ApprovalBy::Unspecified);
        assert_eq!(kind_of("other"), CheckpointKind::Unspecified);
    }

    /// Part 30 (CONTRACTS-30.md 5.2): the question of a tool of Chief is
    /// the note of an engine question with `once`, and the note of every
    /// other engine question is as it was.
    #[test]
    fn e3003_the_question_of_a_tool_of_chief_is_marked_once() {
        let input = json!({ "workspace": "w1" });
        let plain = parsed(hub_approval(
            "hub-1",
            "mcp__bastion__run_agent",
            "Run another agent",
            "Runs one.",
            &input,
            "bastion",
        ));
        assert_eq!(
            plain,
            json!({
                "bastion": "hub_approval",
                "request_id": "hub-1",
                "tool_name": "mcp__bastion__run_agent",
                "title": "Run another agent",
                "description": "Runs one.",
                "input": { "workspace": "w1" },
                "server": "bastion",
            })
        );
        let once = parsed(hub_approval_once(
            "hub-2",
            "mcp__bastion__merge_pull_request",
            "Merge a pull request",
            "Merge PR #42.",
            &input,
            "bastion",
        ));
        assert_eq!(
            once,
            json!({
                "bastion": "hub_approval",
                "request_id": "hub-2",
                "tool_name": "mcp__bastion__merge_pull_request",
                "title": "Merge a pull request",
                "description": "Merge PR #42.",
                "input": { "workspace": "w1" },
                "server": "bastion",
                "once": true,
            })
        );
        assert_eq!(kind(&once), Some("hub_approval"));
    }

    /// Part 30 (CONTRACTS-30.md 5.2): the decoder of each kind of agent that
    /// a thread runs on gives the question marked `once` the options Allow
    /// once and Deny only, and every other engine question the three of
    /// before.
    #[test]
    fn e3003_each_decoder_offers_no_always_for_a_question_marked_once() {
        use crate::journal::Source;
        use pb::ApprovalOption::{AllowAlways, AllowOnce, Deny};
        use pb::agent_event::Body;

        /// The options of the question that `note` asks in a turn that is open.
        fn options(mut push: impl FnMut(&[u8]) -> Vec<pb::AgentEvent>, note: &[u8]) -> Vec<i32> {
            let (prompt_id, turn_id) = ("00000000-0000-4000-8000-000000000001", "10000000-0000-4000-8000-000000000001");
            let blocks = [pb::PromptBlock {
                block: Some(Block::Text("Go".into())),
            }];
            for start in [
                process(4242, "1.0.0", false, "a"),
                prompt(prompt_id, &blocks),
                turn(turn_id, prompt_id, &blocks),
            ] {
                push(&start);
            }
            let asked = push(note).into_iter().find_map(|event| match event.body {
                Some(Body::ApprovalRequested(asked)) => Some(asked),
                _ => None,
            });
            asked.expect("a question").options
        }

        let input = json!({ "workspace": "w1" });
        let plain = hub_approval(
            "hub-1",
            "mcp__bastion__run_agent",
            "Run another agent",
            "Runs one.",
            &input,
            "bastion",
        );
        let once = hub_approval_once("hub-2", "mcp__bastion__push_branch", "Push a branch", "Push it.", &input, "bastion");
        for (note, wanted) in [
            (&plain, vec![AllowOnce as i32, AllowAlways as i32, Deny as i32]),
            (&once, vec![AllowOnce as i32, Deny as i32]),
        ] {
            let mut claude = crate::claude::decode::Decoder::new();
            let mut codex = crate::codex::decode::Decoder::new();
            let mut acp = crate::acp::decode::Decoder::new();
            assert_eq!(options(|n| claude.push(Source::Engine, 1, n, None), note), wanted, "claude");
            assert_eq!(options(|n| codex.push(Source::Engine, 1, n, None), note), wanted, "codex");
            assert_eq!(options(|n| acp.push(Source::Engine, 1, n, None), note), wanted, "acp");
        }
    }

    #[test]
    fn p30_blocks_round_trip_and_a_wrong_entry_is_left_out() {
        assert_eq!(blocks_of(&blocks_value(&blocks())), blocks());
        assert_eq!(blocks_of(&json!("no list")), []);
        let odd = json!([{ "type": "text" }, { "type": "video" }, 5, { "type": "text", "text": "kept" }]);
        assert_eq!(
            blocks_of(&odd),
            [pb::PromptBlock {
                block: Some(Block::Text("kept".into()))
            }]
        );
    }
}
