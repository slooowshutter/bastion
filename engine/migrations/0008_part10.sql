-- Part 10 (CONTRACTS-10.md 2.1): the ideas of the voice agent and the
-- feedback of the agents. No foreign key: a feedback outlives its chat.

CREATE TABLE idea (
  idea_id     TEXT PRIMARY KEY NOT NULL,
  title       TEXT NOT NULL,
  body        TEXT NOT NULL,
  summary     TEXT NOT NULL,
  transcript  TEXT NOT NULL,
  source      TEXT NOT NULL CHECK (source IN ('voice', 'typed')),
  created_ms  INTEGER NOT NULL,
  device_id   TEXT NOT NULL,
  saved_ms    INTEGER NOT NULL
);
CREATE INDEX idea_by_created ON idea (created_ms DESC);

CREATE TABLE feedback (
  feedback_id  TEXT PRIMARY KEY NOT NULL,
  kind         TEXT NOT NULL CHECK (kind IN ('missing_tool', 'bad_design', 'error')),
  title        TEXT NOT NULL,
  details      TEXT NOT NULL,
  state        TEXT NOT NULL CHECK (state IN ('new', 'accepted', 'dropped')),
  chat_id      TEXT NOT NULL,
  workspace_id TEXT NOT NULL,
  project_id   TEXT NOT NULL,
  agent        TEXT NOT NULL,
  model        TEXT NOT NULL,
  created_ms   INTEGER NOT NULL
);
CREATE INDEX feedback_by_chat ON feedback (chat_id, created_ms);
CREATE INDEX feedback_by_created ON feedback (created_ms DESC);
