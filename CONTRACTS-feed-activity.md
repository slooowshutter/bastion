# Recent activity in Workspace Feed

An extension to CONTRACTS-feed.md. Provide a manual check of recent actions observed by this running host for one Git workspace. A limited list cannot prove that nothing happened. No history is recovered from Git metadata, logs, settings or receipts. No change to what the owner or an agent may do.

## Protocol and scope

Add protocol 2 app-only read_workspace_activity (401), beside, never shared or stored, returning workspace_activity (248). No version 1, replay or automatic fallback. Use the exact ReadBranchCommits identity and validation including ready, unmoved, unarchived, non-Chief Git project, exact branches and creation time. Also require a positive exact project creation time, its valid organization ID and the SHA-256 of its published origin URL bytes, including the empty string. Require the same verified target before and after reading. No Git operation, other process, directory scan, network access or additional tool.

```proto
message ReadWorkspaceActivity {
  ReadBranchCommits target = 1;
  uint64 project_created_ms = 2;
  string organization_id = 3;
  bytes origin_sha256 = 4;
}

enum WorkspaceActivityKind {
  WORKSPACE_ACTIVITY_KIND_UNSPECIFIED = 0;
  WORKSPACE_ACTIVITY_KIND_STAGE_CHANGED = 1;
  WORKSPACE_ACTIVITY_KIND_PUSHED = 2;
  WORKSPACE_ACTIVITY_KIND_OPENED_REQUEST = 3;
  WORKSPACE_ACTIVITY_KIND_CHECK_PASSED = 4;
}

message WorkspaceActivityEntry {
  string event_id = 1;
  uint64 at_ms = 2;
  WorkspaceActivityKind kind = 3;
  WorkspaceStage previous = 4;
  WorkspaceStage current = 5;
  uint32 request_number = 6;
  string head = 7;
}

message WorkspaceActivity {
  ReadWorkspaceActivity target = 1;
  repeated WorkspaceActivityEntry entries = 2;
  bool cut = 3;
}
```

## Recording

Keep only the typed rows and scope above in RAM per running engine. Bound the whole collection across all workspaces by both USAGE_ROWS_MAX and USAGE_REPORT_BYTES using encoded scope and row sizes. Evict oldest observations as necessary. Never include a command, URL, path, repository text, tool output, message, account, device or actor. Each event has one new host v4 ID and positive signed-range UTC milliseconds at the observation. Fail closed on invalid identity. Do not change any operation’s result if recording is unavailable.

* STAGE_CHANGED records two distinct known WorkspaceStage values only when a previously published progress stage is replaced for the same verified scope. No starting stage, suggested stage or progress-only changes. Keep any comparison data bounded to that same engine run and the live workspace set. No blocking in the registry lock.
* PUSHED follows only an explicit successful push_branch. Do not claim number of commits, originator or details. Never hook the shared invalidation for a failed, indirect or merge operation.
* OPENED_REQUEST follows only a confirmed new create_pull_request, positive number matching the creation output and readback. Reject an existing, absent or inconsistent result for recording.
* CHECK_PASSED is a local check completed on the Mac under E4528. Record the exact checked full object ID in head after both source checks and the successful persisted result, once for its original execution. A stored replay, reservation, failure, interruption, or changed revision gives no row. A check is not an individual test count.

Other fields stay at their zero values. Use the same privacy and limits as branch history. On read, newest observations first in insertion order even with equal times. Exact echoed target. Reject malformed input. Cap the entire encoded answer including the command result envelope. Mark cut upon any eviction or omission. The result is always a partial history of this engine run. Return safe failures, no silent downgrade. Keep disk work off async executors and avoid acquiring store locks while holding a history or registry lock.

## Mac

Offer a deliberate Check recent activity in Feed for a verified live target. No automatic requests, retries, subscriptions or storage. Verify the exact visit, connection and generation, workspace, project, organization, origin, coverage and visibility when sending and receiving. Clear when authority changes. Label each result as recent events observed since the host started and disclose any truncation and unavailability. Keep current facts distinct. Place the events on their recorded dates in the existing layouts, with original filters, honest times and typed summaries. No guessed attribution to a turn, hidden action, live status claim or external navigation.
