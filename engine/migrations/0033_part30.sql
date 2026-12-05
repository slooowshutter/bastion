-- Part 30, Chief (CONTRACTS-30.md 2.4). Additive.
-- The project of Chief's threads (section 1).
ALTER TABLE project ADD COLUMN chief INTEGER NOT NULL DEFAULT 0;
-- pb::WorkspaceLevel (section 3). 1: You steer.
ALTER TABLE workspace ADD COLUMN level INTEGER NOT NULL DEFAULT 1;
-- The thread of Chief that follows the workspace. Empty: none.
ALTER TABLE workspace ADD COLUMN chief_thread_id TEXT NOT NULL DEFAULT '';
-- Who wrote the prompt: '' (the owner), 'chief' or 'bastion'.
ALTER TABLE chat_prompt ADD COLUMN author TEXT NOT NULL DEFAULT '';

CREATE TABLE chief_action (
  action_id   TEXT PRIMARY KEY,
  state       INTEGER NOT NULL,
  created_ms  INTEGER NOT NULL,
  body        BLOB NOT NULL          -- pb::ChiefAction
) STRICT;
CREATE INDEX chief_action_state ON chief_action (state, created_ms);

CREATE TABLE chief_item (
  item_id     TEXT PRIMARY KEY,
  answered_ms INTEGER NOT NULL,
  created_ms  INTEGER NOT NULL,
  body        BLOB NOT NULL          -- pb::ChiefItem
) STRICT;
CREATE INDEX chief_item_open ON chief_item (answered_ms, created_ms);

-- A question of an agent that Chief answered (7.3).
CREATE TABLE chief_decision (
  workspace_id TEXT NOT NULL,
  at_ms        INTEGER NOT NULL,
  question     TEXT NOT NULL,
  answer       TEXT NOT NULL
) STRICT;
CREATE INDEX chief_decision_workspace ON chief_decision (workspace_id, at_ms);

CREATE TABLE plan (
  plan_id     TEXT PRIMARY KEY,
  state       INTEGER NOT NULL,
  created_ms  INTEGER NOT NULL,
  body        BLOB NOT NULL          -- pb::Plan
) STRICT;
CREATE INDEX plan_state ON plan (state, created_ms);
