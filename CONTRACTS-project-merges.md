# Merged today in one repository

The owner can explicitly check how many same-repository changes GitHub reports merged today in a selected project. This includes every author and base branch. It does not imply that a particular workspace, agent or user merged the change.

Protocol 2 adds app-only `read_project_merges` (389) and `project_merges` (243). As with E4336, run beside other commands, with no mutation, subscription, read mark, storage, deduplication, replay, result sharing or old-host fallback.

```proto
message ReadProjectMerges {
  string project_id = 1;
  uint64 project_created_ms = 2;
  string organization_id = 3;
  uint64 organization_created_ms = 4;
  string git_login_id = 5;
  string repo = 6;
  uint64 from_ms = 7;
}

message ProjectMerge {
  uint64 number = 1;
  string merged_at = 2;
}

message ProjectMerges {
  ReadProjectMerges target = 1;
  repeated ProjectMerge merges = 2;
  bool cut = 3;
}
```

The tap selects one current paired Mac and a Git project in its current organization. Bind to the connection generation, pairing, project and organization IDs and creation times, the assigned GitHub login ID, and the exact owner/name derived from the origin. The client supplies the positive start of its local day as from_ms. No supplied path, URL, branch, author, tool option, search string or credential is accepted.

The existing GitHub timestamp parser accepts at most 35 UTF-8 bytes (GITHUB_TIME_MAX_BYTES). Both clients and the host check the original field against this bound before reducing precision.

Off the executor, capture the matching stored records together. Require valid IDs, positive and matching creation times, non-Chief Git project, exact project ownership, valid GitHub origin, and existing assigned login. Keep the login, its creation identity, origin, and project folder stable. Recheck all of them after the read. Use the captured organization and login environment with the project's main path, never an ambient substitute. A workspace need not be open.

Make one bounded read with the existing gh_whole helper. Form R only from the verified origin with github_repo. Derive D on the host as the UTC calendar date YYYY-MM-DD of from_ms with the existing local_time(ms, None). Reject out-of-calendar input. Use the following arguments in order.

```
gh pr list --repo R --state merged --search merged:>=D --limit PR_LIST_MAX --json number,url,state,isCrossRepository,mergedAt
```

The date argument narrows the search to the UTC day containing local midnight and later. Do not change the branch list, cache or refresh behavior of CONTRACTS-6 §5.4. Require an array of at most PR_LIST_MAX rows. Mark cut exactly when the raw page is full, before excluding forks. Require a unique positive integer number, canonical https://github.com/R/pull/NUMBER URL (ASCII case differences in R allowed), explicit MERGED state, explicit Boolean isCrossRepository and a valid UTC Z merge timestamp on or after D. Reject the whole read on malformed rows, duplicates, stale state, tool failure, or inconsistent output. Never turn failures into a count of zero. Exclude cross-repository changes. Return only the echoed request, numbers and UTC timestamps of eligible rows, and cut. Never include tool output, titles, authors, branch names, folder names or error details. Use fixed errors and existing tool timeouts.

On the client revalidate the echoed target and all fields, positive unique numbers, dates, no unknown fields, bounded length and plausible cut flag. Mirror PR_LIST_MAX from CONTRACTS-6 §5.4 in Limits.prListMax. Count dates from the actual start of the current local calendar day up to, but excluding, the time of the tap. Do not assume a day has a fixed length. Do not infer merge time from an update, stage, notification or commit. Show the scoped repository, source Mac, observation time and attribution to GitHub. A capped page with matches establishes a lower bound only. A capped page without matches cannot establish zero. Never imply a complete count across projects or Macs.

Revalidate before sending and on delivery and display. Clear after a changed target, day, zone, connection, pairing, project, organization, login, visit, or when the view becomes inactive. No automatic fetching on launch, appearance, other refresh, scroll, selection updates, time change or reconnection. A new explicit check replaces any old result. Older hosts and rejected checks show an unavailable state.
