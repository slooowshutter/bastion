# Owner memories

## 1. Scope

Memory belongs to one Mac. A paired app or the local app can read it or change it explicitly. An agent, the CLI and an unauthenticated device cannot. Nothing automatically saves a chat, guesses a fact, changes instructions or forwards a note to an agent. The Mac app must identify the selected machine, disclose this boundary and never mix selections, replies, drafts or Undo across machines, accounts or connections. An older host that lacks the command gets no fallback.

## 2. Commands

Both are protocol 2, app only, on the ordinary command lane. All IDs, including revisions, are lower-case UUID v4 as in CONTRACTS.md §3. Only a first list with no file has the empty revision.

- `list_owner_memories` (354) returns `owner_memories` (220), a complete ordered list and revision. It has no stored result. The host never publishes words on a stream.
- `change_owner_memory` (355) compares `expected_revision` exactly while holding the same lock as the write. A mismatch returns FAILED_PRECONDITION. Success gives the collection a fresh random revision. The stored result is only `done` or a safe error. A client reloads after success and after an uncertain result. Never replay a mutation on another connection.
- `remember` adds a new ID at the front. A nonempty `after_id` inserts after that existing memory. `revise` changes the words or kind of an existing memory in place and preserves its origin and time. `forget_id` removes the entire entry. A missing target returns NOT_FOUND. A duplicate create returns ALREADY_EXISTS. Undo is a new explicit remember using the previous words and position with the revision just read after forgetting. The host records a fresh time. There is no durable copy for Undo.
- A note is one of Rule, Fact, Decision, Brief or Idea. Only the owner supplies it. The host sets `learned_ms` from its clock. Trim leading and trailing whitespace and convert line breaks to spaces. Empty input, NUL or other control characters, unknown kinds, invalid identifiers and invalid commands return INVALID_ARGUMENT.
- Use the existing CONTRACTS-10 §1 text and list budgets. Words are at most `IDEA_TEXT_MAX_BYTES` in UTF-8 before normalization and after it. Up to `IDEA_LIST_MAX` entries fit and the encoded collection is at most `IDEA_LIST_BYTES`. Reject additions exceeding a collection budget with LIMIT_EXCEEDED. Never truncate data or return a partial collection.

## 3. Persistence

One `state/owner-memories.pb` contains the exact encoded `OwnerMemories` of §2. Use a private file with mode 0600. A missing file means an empty collection. A present file must be regular, private and singly linked. Never follow a symlink. Refuse an unreadable, malformed, oversized, noncanonical or newer unknown format without replacing it. Serialize read, validate, compare and atomic replacement for all clones of the engine on a blocking worker. This file is separate from chats, credential files, SQLite, workspace transfers and the agent's own memory. No commands, words or file contents in diagnostics.
