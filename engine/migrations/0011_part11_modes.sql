-- Part 11 (CONTRACTS-11.md 9.6): the approval mode of each agent entry.
-- No row: auto.

CREATE TABLE agent_approval_mode (
  agent      TEXT PRIMARY KEY NOT NULL,
  mode       TEXT NOT NULL CHECK (mode IN ('auto', 'ask')),
  changed_ms INTEGER NOT NULL
);
