-- Part 14 (CONTRACTS-14.md section 1). Additive: the agent of a chat can
-- change in the middle.

-- One row for each agent that left a chat, or that a pick waits for: what it
-- needs to come back (CONTRACTS-14.md 2.2 step 4, 2.1 rule 6).
CREATE TABLE chat_session (
  chat_id            TEXT NOT NULL REFERENCES chat (chat_id) ON DELETE CASCADE,
  agent              TEXT NOT NULL,
  account            TEXT NOT NULL,
  model              TEXT NOT NULL,
  effort             TEXT NOT NULL,
  native_session_id  TEXT NOT NULL,
  -- The newest turn of the chat when this agent left it. '' when the chat had none.
  last_turn_id       TEXT NOT NULL,
  left_ms            INTEGER NOT NULL,
  PRIMARY KEY (chat_id, agent)
);

ALTER TABLE chat ADD COLUMN first_agent TEXT NOT NULL DEFAULT '';
UPDATE chat SET first_agent = agent;
-- The agent that the chat changes to at the end of the turn that runs. '': none.
ALTER TABLE chat ADD COLUMN next_agent TEXT NOT NULL DEFAULT '';

-- The agent of each turn and its kind ('claude', 'codex' or 'acp'), so a read
-- of a journal needs no registry (CONTRACTS-14.md 3.3).
ALTER TABLE chat_turn ADD COLUMN agent TEXT NOT NULL DEFAULT '';
ALTER TABLE chat_turn ADD COLUMN agent_kind TEXT NOT NULL DEFAULT '';
UPDATE chat_turn SET agent = (SELECT c.agent FROM chat c WHERE c.chat_id = chat_turn.chat_id);
UPDATE chat_turn SET agent_kind = COALESCE((SELECT a.kind FROM agent a WHERE a.agent_id = chat_turn.agent), 'claude');
