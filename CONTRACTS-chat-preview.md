# Recorded chat preview

An app on protocol 2 can request a private one-line preview for a displayed chat. The request runs beside other work with no deduplication, command storage, decision, watch, change of read state or replay. It uses command read_chat_preview (366) and result chat_preview (228).

```proto
// CONTRACTS-chat-preview.md. A private, read-only snapshot of a chat's latest assistant line.
message ReadChatPreview {
  string workspace_id = 1;
  string chat_id = 2;
  uint64 chat_created_ms = 3;
  uint64 through_seq = 4;
}

message ChatPreview {
  ReadChatPreview target = 1;
  // Zero with an empty line if no safe completed reply was found in the page.
  uint64 reply_seq = 2;
  string line = 3;
}
```

Use the checked recent-tools page rules for target identity, before and after the read, and the same one-page journal bound. Do not fetch earlier pages or inspect a chat of a different owner. Reject malformed or inconsistent sequence ranges. The preview describes only events through the observed sequence. No live subscription is implied.

Select the most recent top-level completed assistant text in the page. A helper's reply, private reasoning, tool data, user input, commands, failed or partial output and attachments cannot provide a preview. Use only its first nonempty trimmed text line. If absent, cut at source, unsafe or sensitive, return the echoed target with zero reply_seq and empty line. Do not substitute an earlier reply for an unsafe one. Apply existing log secret detection before shortening. Withhold control characters, directional controls and URLs. Use TITLE_MAX_BYTES for the UTF-8 byte limit and the existing character-safe text helper. Return only the line and its event sequence with the target. No transcript or raw excerpts in diagnostics.

The app may ask when the owner opens a workspace's chats or chooses a preview. Use a single checked connection generation without retries or fallback on older hosts. Revalidate exact identities, recorded position and visible visit before applying results. Present the line as plain text with privacy protection. Never persist or index it or include it in notifications. A missing or unavailable preview does not prevent navigation.
