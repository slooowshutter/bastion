# Workspace Feed

## Local branch history (E3823)

An app on protocol 2 can explicitly request `read_branch_commits` (363) and receive `branch_commits` (225). This read runs beside other commands and is never stored. It does not start a subscription. Older hosts may decline it. Do not retry automatically.

```proto
// CONTRACTS-feed.md. Local history of one ready workspace, on explicit request.
message ReadBranchCommits {
  string workspace_id = 1;
  string project_id = 2;
  uint64 workspace_created_ms = 3;
  string branch = 4;
  string base_branch = 5;
}

message BranchCommit {
  string sha = 1;
  uint64 committed_ms = 2;
  string subject = 3;
  uint32 files = 4;
  uint64 lines_added = 5;
  uint64 lines_removed = 6;
  bool subject_cut = 7;
}

message BranchCommits {
  ReadBranchCommits target = 1;
  string head = 2;
  string base = 3;
  bool remote_base = 4;
  repeated BranchCommit commits = 5;
  bool cut = 6;
}
```

The target is the current ready Git workspace, unmoved and unarchived, in this project, with that creation time, branch and configured base branch. Compare raw identifiers. Resolve the real worktree of this repository, its symbolic HEAD on that exact branch, and the same base as the line counts in CONTRACTS-22 §3. With an origin, use the local tracking ref of its base branch and set `remote_base`. Without an origin use the local branch. Reject unresolved, shallow or unrelated histories, changed identities and ref changes during the read. Return the target and both full commit object IDs. This is a snapshot of local refs. No fetch, lazy network read, push, hooks, external diff, text conversions, working tree or index change. Accept no arbitrary revision or path.

List commits reachable from head excluding those reachable from base, in Git's topological order, newest children before parents. No other refs. Give full lowercase SHA-1 or SHA-256, positive UTC committer time in milliseconds, and the single-line subject. Mask using `logs::redact` before shortening to `PR_TITLE_MAX` bytes on a character boundary. Omit a malformed, control or bidirectional override subject. Mark an omitted or shortened subject with `subject_cut`. No body, identity, path, raw Git errors or remote URL. Count changed paths and added and removed text lines against the first parent, with rename detection off. Binary changes count as files and contribute no lines. No date-based attribution to a chat, a tool or a checkpoint.

Use the existing `TOOL_TIMEOUT`, `TOOL_WHOLE_OUTPUT_MAX_BYTES`, `USAGE_ROWS_MAX` and `USAGE_REPORT_BYTES`. Return a prefix that fits both report limits including the envelope, with `cut` for any omitted commits. Reject an oversized tool response, incomplete or malformed records or invalid counts, with a fixed error. A `cut` report cannot prove a total. A failed read cannot establish an empty history.
