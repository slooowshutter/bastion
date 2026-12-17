# Chief answers today (E4548)

The owner may explicitly check today's Chief answers on one selected verified Mac (the local engine with a verified identity or a pinned paired host) in Needs you. This is a separate view of persisted answers inside Done today for the All filter. Do not add these rows to local totals, combine machines, claim which device or person answered, or infer a complete history from the disappearance of an item. Keep locally confirmed receipts unchanged. Never reopen or resend a Chief item. Answering may already have resumed a thread or advanced a lane (CONTRACTS-30 §§2,7).

Protocol 2 adds app-only read_chief_answers (397) returning chief_answers (246). Run beside other work. No storage of requests or replies, sharing, deduplication, replay, older command fallback, mutation, subscription, read marks or background refresh.

```proto
message ReadChiefAnswers {
  uint64 from_ms = 1;
  uint64 to_ms = 2;
}

enum ChiefReceiptOutcome {
  CHIEF_RECEIPT_OUTCOME_UNSPECIFIED = 0;
  CHIEF_RECEIPT_OUTCOME_QUESTION_ANSWERED = 1;
  CHIEF_RECEIPT_OUTCOME_LOOKS_RIGHT = 2;
  CHIEF_RECEIPT_OUTCOME_SOMETHING_WRONG = 3;
  CHIEF_RECEIPT_OUTCOME_WORKS = 4;
  CHIEF_RECEIPT_OUTCOME_DOES_NOT_WORK = 5;
}

message ChiefReceipt {
  string item_id = 1;
  uint64 answered_ms = 2;
  ChiefReceiptOutcome outcome = 3;
}

message ChiefAnswers {
  ReadChiefAnswers target = 1;
  repeated ChiefReceipt receipts = 2;
  bool cut = 3;
}
```

Bounds are positive SQLite millisecond times, from_ms inclusive and to_ms exclusive, strictly ordered. Accept a span up to CHIEF_ANSWER_WINDOW (25 hours to cover a repeated DST hour). Return up to CHIEF_ANSWERS_MAX = CHIEF_ITEMS_OPEN_MAX (CONTRACTS-30 §2). Mirror these as Limits.chiefAnswerWindow in seconds and Limits.chiefAnswersMax. A client captures its actual local calendar start of day through the tap, converting both endpoints with the same finite, verified live Mac clock offset, handling overflow before conversion. Unsupported dates and longer windows are unavailable.

Use the existing chief_item_open index. In a single off-executor query select answered rows in range, newest answered_ms first, then created_ms descending, then rowid descending. Read at most one extra row to set cut exactly. Decode one body at a time and keep only the minimal receipt. Validate unique canonical item IDs, matching stored IDs and times, positive creation no later than the answer and a recognized answer consistent with the original kind and choices (CONTRACTS-30 §7). A question needs a valid choice or a note. For results require right or wrong and a note for wrong. For tests require works or does_not_work. Reject malformed or inconsistent data and read failures with a safe error, never a partial result or a false empty state. Return only the echoed target, receipt list and cut. Never return or log titles, notes, choice strings, URLs, workspace or thread fields, raw data or private errors.

Require a current verified connection, host and generation with no replacement during the read. Reject unknown fields or outcomes, inconsistent response, invalid or repeated IDs, reversed ordering, impossible cut, invalid window or timestamps outside the request. A capped list is only the latest results. Show the machine, check time, answer times converted to local time, safe outcome labels and a clear empty, truncated or unavailable state as appropriate. No raw IDs in UI. Revalidate selection, generation, clock source, epoch, day, time zone, visit and filters before sending and on delivery and display. Drop results on change or dismissal. A new tap makes a fresh read.
