# Recorded turn preview

On an explicit request an app on protocol 2 can read a preview of one completed turn of a single chat in a recorded usage report. Command `read_turn_preview` (364) runs beside other work and is never stored, result `turn_preview` (226). No automatic retry or fallback on older hosts.

```proto
// CONTRACTS-turn-preview.md. Explicit, read-only view of one recorded turn.
message ReadTurnPreview {
  string workspace_id = 1;
  string chat_id = 2;
  uint64 chat_created_ms = 3;
  string turn_id = 4;
  uint64 usage_ms = 5;
  TurnStatus outcome = 6;
}

message TurnPreview {
  ReadTurnPreview target = 1;
  string prompt = 2;
  bool prompt_cut = 3;
  string response = 4;
  bool response_cut = 5;
  string failure = 6;
  bool failure_cut = 7;
}
```

Check raw identifiers, chat creation, workspace membership, the unique indexed turn, and read only this turn from the stored journal. The chat is in the current ready workspace on the chosen host. Reject incomplete or ambiguous evidence, missing, archived, moved or stale targets, and raw identity or outcome changes. Verify against the last stored usage_updated with nonempty turn entries preceding the matching turn_completed as engine/agent/src/usage.rs does. Its ts_ms is usage_ms. The completion timestamp need not be the same. Never infer ownership from a date, row number or title. Return the target unmodified.

Show the first completed nonsynthetic user message's text blocks, the last completed top-level assistant text and, only on failure, the recorded error message. Exclude redacted, nested, reasoning, synthetic and tool data, file and attachment metadata and uncompleted messages. Never substitute text from another turn or frame. Empty means unavailable. Preserve existing text_cut or omitted parts with each cut flag. Mask sensitive content before shortening each field at PROMPT_PREVIEW_MAX_BYTES using the shared redaction and character-safe helpers. Never log the text, return a user-controlled error, render active links or markdown, persist or share the preview. The app applies its own privacy checks, permits only the same active host visit and recorded turn, and discards results when selection changes. No subscription, unread changes, prompt or other action is triggered.