# Recent recorded turns

A user can inspect the completed turns in one selected agent's recent journal page. The protocol 2 command `read_recent_turns` (388) returns `recent_turns` (242) for apps only. It runs beside other commands, without storage, deduplication, result sharing, subscription, a read mark, replay or any mutation. A missing capability leaves the view unavailable.

```proto
message ReadRecentTurns {
  string workspace_id = 1;
  string chat_id = 2;
  uint64 chat_created_ms = 3;
  uint64 through_seq = 4;
}

message RecordedTurn {
  uint64 started_seq = 1;
  uint64 started_ms = 2;
  ChatTurnOutcome outcome = 3;
}

message RecentTurns {
  ReadRecentTurns target = 1;
  uint64 first_seq = 2;
  repeated RecordedTurn turns = 3;
}
```

Use the recent-tools read rules for the exact target, chat owner and ready workspace before and after the read. Read only the page ending at the observed through_seq. Validate its stored sequence range with the existing page rules. Never return event bodies, turn IDs, prompt IDs, error details, messages or tools. A rejected page has a fixed error with no event contents.

Match stored TurnStarted and TurnCompleted events in order, by the same nonempty, safe, unique turn ID. For each complete pair require a positive start time at or after chat creation and a completion time at or after the start. Preserve the completion's status, sequence, timestamp and optional reported duration as in ChatTurnOutcome, including a reported zero. Accept only completed, failed, interrupted and max-turns statuses. A page may start midway through an earlier turn when first_seq exceeds one. Omit only that unmatched leading completion, and omit a still-open trailing start. Reject repeated, overlapping, reversed, unpaired or ambiguous boundaries. Do not require consecutive turns to have consecutive event sequence numbers or infer missing events from time gaps.

The app pins the explicit read to one connection generation, host, chat, workspace, creation time, observed cursor and visible visit. Check the echoed target, page bounds and ordered nonoverlapping sequence pairs independently. Reject malformed or unknown data, including impossible dates. Clear when the visible target changes. Label results as recent recorded turns and disclose the bounded page when first_seq exceeds one. Use the Mac's verified clock for wall times. Distinguish elapsed time including waits from reported duration. Never estimate an end from usage, last activity or the current time. No automatic fetching on display, hover, scroll, focus or reconnection.
