//! The stand-in of `claude` for the recording of card E701 (CONTRACTS-7.md
//! 6.2, step 3). Included by `#[path]` from `e701_record.rs`.
//!
//! At a prompt it streams a short text and one `Write` call, asks for the
//! approval of the call and waits. When the answer comes it gives the result
//! of the call, streams a second text and ends the turn. The path in the call is relative, so no path of
//! the run reaches the recording.

/// The script. Every line is the same at every run: the IDs of the tool call,
/// the request and the messages are fixed.
pub const RECORD_CLAUDE: &str = r#"#!/usr/bin/env python3
import json, sys
TOOL_ID = "toolu_pitwall_v1"
REQUEST_ID = "req-pitwall-v1"
SESSION_ID = "5c7e2f0a-1111-4222-8333-444455556666"
INPUT = {"file_path": "pitwall-v1.txt", "content": "pitwall-v1"}
INTRO = ["I write ", "the file."]
TEXT = ["Done: ", "pitwall-v1.txt holds pitwall-v1."]
USAGE = {"input_tokens": 1, "output_tokens": 1}
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def stream(event):
    emit({"type": "stream_event", "event": event})
if "-p" in sys.argv:
    # The limit probe (CONTRACTS-3.md 17.1): one line in, one result out.
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
for line in sys.stdin:
    got = json.loads(line)
    kind = got.get("type")
    if kind == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
    elif kind == "user":
        emit({"type": "system", "subtype": "init", "session_id": SESSION_ID, "claude_code_version": "0.0.1", "model": "script"})
        stream({"type": "message_start", "message": {"id": "msg_tool"}})
        stream({"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})
        for piece in INTRO:
            stream({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": piece}})
        emit({"type": "assistant", "uuid": "a-intro", "message": {"id": "msg_tool", "model": "script", "content": [{"type": "text", "text": "".join(INTRO)}], "usage": USAGE}})
        stream({"type": "content_block_stop", "index": 0})
        stream({"type": "content_block_start", "index": 1, "content_block": {"type": "tool_use", "id": TOOL_ID, "name": "Write", "input": {}}})
        stream({"type": "content_block_delta", "index": 1, "delta": {"type": "input_json_delta", "partial_json": json.dumps(INPUT)}})
        emit({"type": "assistant", "uuid": "a-tool", "message": {"id": "msg_tool", "model": "script", "content": [{"type": "tool_use", "id": TOOL_ID, "name": "Write", "input": INPUT}], "usage": USAGE}})
        stream({"type": "content_block_stop", "index": 1})
        stream({"type": "message_stop"})
        emit({"type": "control_request", "request_id": REQUEST_ID, "request": {"subtype": "can_use_tool", "tool_name": "Write", "display_name": "Write", "input": INPUT, "description": "pitwall-v1.txt", "tool_use_id": TOOL_ID}})
    elif kind == "control_response" and got.get("response", {}).get("request_id") == REQUEST_ID:
        allowed = got["response"].get("response", {}).get("behavior") == "allow"
        result = "File created successfully at: pitwall-v1.txt" if allowed else "The user denied this tool use."
        emit({"type": "user", "uuid": "u-result", "message": {"role": "user", "content": [{"tool_use_id": TOOL_ID, "type": "tool_result", "content": result, "is_error": not allowed}]}})
        stream({"type": "message_start", "message": {"id": "msg_text"}})
        stream({"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})
        for piece in TEXT:
            stream({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": piece}})
        emit({"type": "assistant", "uuid": "a-text", "message": {"id": "msg_text", "model": "script", "content": [{"type": "text", "text": "".join(TEXT)}], "usage": USAGE}})
        stream({"type": "content_block_stop", "index": 0})
        stream({"type": "message_stop"})
        emit({"type": "result", "subtype": "success", "uuid": "r-turn", "duration_ms": 5, "num_turns": 1, "modelUsage": {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}})
"#;
