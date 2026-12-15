# Recent agent calls

A user may inspect recorded calls without opening or watching the chat. Command `read_recent_tools` (365) and result `recent_tools` (227) require protocol 2. Run beside other commands, apps only, with no storage or result sharing between requests. Never replay a request after disconnect or fall back to reading the transcript on an unsupported host.

```proto
// CONTRACTS-recent-tools.md. A private, one-page snapshot, not a subscription.
message ReadRecentTools {
  string workspace_id = 1;
  string chat_id = 2;
  uint64 chat_created_ms = 3;
  uint64 through_seq = 4;
}

message RecentTools {
  ReadRecentTools target = 1;
  uint64 first_seq = 2;
  repeated AgentEvent events = 3;
}
```

The target contains the workspace and chat IDs and chat creation time from the current host stream, plus that chat's latest known positive stored sequence number (below UInt64.max). Check all four, the current chat membership, and the ready workspace before and after the read. The live chat may have advanced past this point. It may never be behind. Reject invalid or stale targets, including removal and replacement. Validate the single read_events page through that sequence as in CONTRACTS-3 §11. Return the exact target and the page's original first_seq, even when there were no tools. No retries or older reads.

Include only stored item_started, item_updated and item_completed for tool_call in ascending sequence order, with their original seq, ts_ms, turn_id and item_id. Do not send raw_ref, any prose, prompt, message, attachment, approval or other event. Rebuild the item from its ID, kind, tool_kind, status, input_json, input_cut, output and output_cut only. No path, name, title or command as a separate field. Reject ambiguous identities including conflicting turn or kind for a tool, mismatched enclosing ID or redacted tool. An omitted earlier input stays unknown. Never show a partial input or output. Suppress the whole field and set its cut flag when cut or masked by the host's log redaction. Include output only at completion. Use fixed safe errors without echoing any content.

Applications independently verify the target, sequence range, identities and kinds. Fold the page in isolation and keep only ended, sanitized calls. Use the existing tool content checks. Show the snapshot's limited scope and absence of earlier data when first_seq exceeds one. Clear on any change of the active owner, visit, connection, epoch or target. No watches, acknowledgements, storage, permissions, live timing or actions from these results.
