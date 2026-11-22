-- Part 11 (CONTRACTS-11.md 4.1): one row per start of a chat that ended.

CREATE TABLE chat_start (
  start_id        TEXT PRIMARY KEY NOT NULL,
  chat_id         TEXT NOT NULL,
  workspace_id    TEXT NOT NULL,
  organization_id TEXT NOT NULL,
  agent           TEXT NOT NULL,
  agent_version   TEXT NOT NULL,
  account         TEXT NOT NULL,
  host            TEXT NOT NULL,
  started_ms      INTEGER NOT NULL,
  total_ms        INTEGER NOT NULL,
  prepare_ms      INTEGER,
  spawn_ms        INTEGER,
  hooks_ms        INTEGER,
  checkpoint_ms   INTEGER,
  mcp_ms          INTEGER,
  first_reply_ms  INTEGER,
  mcp_connected   INTEGER NOT NULL,
  mcp_needs_auth  INTEGER NOT NULL,
  mcp_failed      INTEGER NOT NULL,
  mcp_other       INTEGER NOT NULL,
  outcome         TEXT NOT NULL CHECK (outcome IN ('ok', 'failed', 'stopped')),
  steps           BLOB NOT NULL
);
CREATE INDEX chat_start_by_chat ON chat_start (chat_id, started_ms DESC);
CREATE INDEX chat_start_by_started ON chat_start (started_ms DESC);
