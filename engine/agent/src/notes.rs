//! The lead's. The notes of the engine: the payload of a journal record with
//! the source `Engine` (CONTRACTS-3.md section 4).
//!
//! A note is one JSON object. Its key `pitwall` names the kind. The session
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

use pitwall_protocol::pb;
use serde_json::{Value, json};

fn bytes(note: Value) -> Vec<u8> {
    note.to_string().into_bytes()
}

/// `send_prompt` was accepted.
pub fn prompt(prompt_id: &str, blocks: &[pb::PromptBlock]) -> Vec<u8> {
    bytes(json!({ "pitwall": "prompt", "prompt_id": prompt_id, "blocks": blocks_value(blocks) }))
}

/// Written just before the engine writes the user frame of that prompt.
pub fn turn(turn_id: &str, prompt_id: &str, blocks: &[pb::PromptBlock]) -> Vec<u8> {
    bytes(json!({
        "pitwall": "turn",
        "turn_id": turn_id,
        "prompt_id": prompt_id,
        "blocks": blocks_value(blocks),
    }))
}

/// An agent process started.
pub fn process(pid: u32, version: &str, resume: bool, account: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "process", "pid": pid, "version": version, "resume": resume, "account": account }))
}

/// The agent process ended. `reason` is `stopped`, `crashed`, `idle` or
/// `engine_stop`.
pub fn exit(code: Option<i32>, signal: Option<&str>, reason: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "exit", "code": code, "signal": signal, "reason": reason }))
}

/// The owner answered an approval. Written just before the engine writes
/// its answer to the agent.
pub fn approval(request_id: &str, outcome: pb::ApprovalOutcome, by: pb::ApprovalBy) -> Vec<u8> {
    bytes(json!({
        "pitwall": "approval",
        "request_id": request_id,
        "outcome": outcome_name(outcome),
        "by": by_name(by),
    }))
}

/// A prompt left the queue before a turn.
pub fn cancel(prompt_id: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "cancel", "prompt_id": prompt_id }))
}

/// A checkpoint was made or found. `turn_id` is empty for a checkpoint of no turn.
pub fn checkpoint(n: u32, kind: pb::CheckpointKind, turn_id: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "checkpoint", "n": n, "kind": kind_name(kind), "turn_id": turn_id }))
}

/// The files were restored to checkpoint `n`. `saved_as` is the number of
/// the `BEFORE_RESTORE` checkpoint that holds the files as they were.
pub fn restore(n: u32, saved_as: u32) -> Vec<u8> {
    bytes(json!({ "pitwall": "restore", "n": n, "saved_as": saved_as }))
}

/// The engine has something to say in the chat: a process that did not
/// start, a checkpoint that failed.
pub fn notice(level: pb::NoticeLevel, text: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "notice", "level": level_name(level), "text": text }))
}

/// A notice with the button that the app shows under it, and what the
/// button is about (CONTRACTS-5.md 18.6 and section 22: the note `notice`
/// gets `action` and `subject`). `action` is a word of 18.6; `subject` is a
/// path relative to the folder of the workspace, or empty.
pub fn notice_action(level: pb::NoticeLevel, text: &str, action: &str, subject: &str) -> Vec<u8> {
    bytes(json!({
        "pitwall": "notice",
        "level": level_name(level),
        "text": text,
        "action": action,
        "subject": subject,
    }))
}

/// The chat goes on under another account, before the next start of a
/// process (CONTRACTS-6.md 9.1). `by` is `user` or `limit`.
pub fn account(from: &str, to: &str, by: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "account", "from": from, "to": to, "by": by }))
}

/// The note `agent` of CONTRACTS-14.md 3.1: the chat goes on with another
/// agent from here. The kinds are `claude`, `codex` or `acp`.
#[derive(Debug, Clone, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
pub struct AgentNote {
    pub from: String,
    pub from_kind: String,
    pub to: String,
    /// The kind of `to`.
    pub kind: String,
    /// The name of the entry of `to`.
    pub name: String,
    pub model: String,
    /// The new agent continues its own native session.
    pub resume: bool,
    /// The turns of the handoff; 0 with none.
    pub turns: u32,
    /// The handoff file, relative to the folder of the workspace; empty with none.
    pub handoff: String,
    /// The count of `process` notes of the chat so far (3.2 rule 2).
    pub processes: u32,
}

/// Writes the note `agent` (CONTRACTS-14.md 3.1).
pub fn agent(note: &AgentNote) -> Vec<u8> {
    bytes(json!({
        "pitwall": "agent",
        "from": note.from,
        "from_kind": note.from_kind,
        "to": note.to,
        "kind": note.kind,
        "name": note.name,
        "model": note.model,
        "resume": note.resume,
        "turns": note.turns,
        "handoff": note.handoff,
        "processes": note.processes,
    }))
}

/// Reads a note `agent`; `None` for another note or a note whose keys do
/// not read. A key that is missing reads as its empty value.
pub fn agent_of(note: &Value) -> Option<AgentNote> {
    if note.get("pitwall").and_then(Value::as_str) != Some("agent") {
        return None;
    }
    let text = |key: &str| note.get(key).and_then(Value::as_str).unwrap_or("").to_string();
    let number = |key: &str| {
        note.get(key)
            .and_then(Value::as_u64)
            .and_then(|n| u32::try_from(n).ok())
            .unwrap_or(0)
    };
    Some(AgentNote {
        from: text("from"),
        from_kind: text("from_kind"),
        to: text("to"),
        kind: text("kind"),
        name: text("name"),
        model: text("model"),
        resume: note.get("resume").and_then(Value::as_bool).unwrap_or(false),
        turns: number("turns"),
        handoff: text("handoff"),
        processes: number("processes"),
    })
}

/// A turn ended at a usage limit and the chat waits (CONTRACTS-6.md 9.2).
/// `resets_at_ms`: the earliest reset of a full window of the account of
/// the chat, or 0 when it is not known.
pub fn limit_wait(resets_at_ms: u64) -> Vec<u8> {
    bytes(json!({ "pitwall": "limit_wait", "resets_at_ms": resets_at_ms }))
}

/// The engine asks the owner before an outside tool or `run_agent` runs
/// (CONTRACTS-4.md section 9 rule 2): `{"pitwall":"hub_approval","request_id":…,
/// "tool_name":…,"title":…,"description":…,"input":…,"server":…}`. `request_id`
/// is `hub-<UUID v4>`, `tool_name` `mcp__pitwall__<hub name>`, `server` the
/// server name or `pitwall` for `run_agent`. The decoder makes
/// `approval_requested` from it with the options `ALLOW_ONCE`, `ALLOW_ALWAYS`
/// and `DENY`.
pub fn hub_approval(request_id: &str, tool_name: &str, title: &str, description: &str, input: &Value, server: &str) -> Vec<u8> {
    bytes(json!({
        "pitwall": "hub_approval",
        "request_id": request_id,
        "tool_name": tool_name,
        "title": title,
        "description": description,
        "input": input,
        "server": server,
    }))
}

/// A `run_agent` call of this chat made a nested chat (CONTRACTS-4.md 13.2
/// rule 6): `{"pitwall":"nested_run","chat_id":…,"agent":…,"model":…,"title":…}`.
/// The decoder makes the event `nested_run` from it.
pub fn nested_run(chat_id: &str, agent: &str, model: &str, title: &str) -> Vec<u8> {
    bytes(json!({ "pitwall": "nested_run", "chat_id": chat_id, "agent": agent, "model": model, "title": title }))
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
                "pitwall": "prompt",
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
                "pitwall": "turn",
                "turn_id": "t1",
                "prompt_id": "p1",
                "blocks": [{ "type": "text", "text": "Line one\nand \"two\" — é" }],
            })
        );
        assert_eq!(
            parsed(notice(pb::NoticeLevel::Warning, "The checkpoint failed")),
            json!({ "pitwall": "notice", "level": "warning", "text": "The checkpoint failed" })
        );
        assert_eq!(
            parsed(process(42, "2.1.322", true, "a")),
            json!({ "pitwall": "process", "pid": 42, "version": "2.1.322", "resume": true, "account": "a" })
        );
        assert_eq!(
            parsed(exit(None, Some("SIGKILL"), "crashed")),
            json!({ "pitwall": "exit", "code": null, "signal": "SIGKILL", "reason": "crashed" })
        );
        assert_eq!(
            parsed(exit(Some(0), None, "idle")),
            json!({ "pitwall": "exit", "code": 0, "signal": null, "reason": "idle" })
        );
        assert_eq!(
            parsed(approval("r1", pb::ApprovalOutcome::AllowSession, pb::ApprovalBy::User)),
            json!({ "pitwall": "approval", "request_id": "r1", "outcome": "allow_session", "by": "user" })
        );
        assert_eq!(parsed(cancel("p1")), json!({ "pitwall": "cancel", "prompt_id": "p1" }));
        assert_eq!(
            parsed(checkpoint(3, pb::CheckpointKind::TurnEnd, "t1")),
            json!({ "pitwall": "checkpoint", "n": 3, "kind": "turn_end", "turn_id": "t1" })
        );
        assert_eq!(parsed(restore(2, 4)), json!({ "pitwall": "restore", "n": 2, "saved_as": 4 }));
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
