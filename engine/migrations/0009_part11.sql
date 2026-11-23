-- Part 11 (CONTRACTS-11.md 2.1): the talks with the voice agent, in parts,
-- every line of them, the talk of an idea, and the voice settings. No talk
-- is ever deleted in part 11.

CREATE TABLE talk (
  talk_id     TEXT PRIMARY KEY NOT NULL,
  device_id   TEXT NOT NULL,
  started_ms  INTEGER NOT NULL,
  title       TEXT NOT NULL
);
CREATE INDEX talk_by_started ON talk (started_ms DESC);

CREATE TABLE talk_part (
  talk_id          TEXT NOT NULL REFERENCES talk (talk_id),
  part             INTEGER NOT NULL,
  conversation_id  TEXT NOT NULL,
  device_id        TEXT NOT NULL,
  started_ms       INTEGER NOT NULL,
  ended_ms         INTEGER NOT NULL,
  end_reason       TEXT NOT NULL CHECK (end_reason IN
                     ('', 'stopped', 'agent', 'phone_lost', 'elevenlabs_lost', 'replaced', 'engine_stopped', 'failed')),
  summary          TEXT NOT NULL,
  PRIMARY KEY (talk_id, part)
);

CREATE TABLE talk_line (
  talk_id  TEXT NOT NULL REFERENCES talk (talk_id),
  seq      INTEGER NOT NULL,
  part     INTEGER NOT NULL,
  who      TEXT NOT NULL CHECK (who IN ('owner', 'agent')),
  text     TEXT NOT NULL,
  at_ms    INTEGER NOT NULL,
  PRIMARY KEY (talk_id, seq),
  FOREIGN KEY (talk_id, part) REFERENCES talk_part (talk_id, part)
);

ALTER TABLE idea ADD COLUMN talk_id TEXT REFERENCES talk (talk_id);
CREATE INDEX idea_by_talk ON idea (talk_id);

CREATE TABLE voice_settings (
  one         INTEGER PRIMARY KEY CHECK (one = 1),
  music       TEXT NOT NULL CHECK (music IN ('keep', 'little', 'more', 'most')),
  voice_id    TEXT NOT NULL,
  voice_name  TEXT NOT NULL,
  updated_ms  INTEGER NOT NULL
);
