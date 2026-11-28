-- The store of part 3 (CONTRACTS-3.md section 9): chats, their turns and
-- prompts, the three usage tables and the checkpoints. A file that ran once is never
-- changed.

CREATE TABLE chat (
    chat_id           TEXT PRIMARY KEY NOT NULL,
    -- A chat row goes only with its workspace (part 6).
    workspace_id      TEXT NOT NULL REFERENCES workspace (workspace_id) ON DELETE RESTRICT,
    -- 'claude' in part 3.
    agent             TEXT NOT NULL,
    -- The alias of the account, for example 'a'.
    account           TEXT NOT NULL,
    title             TEXT NOT NULL DEFAULT '',
    -- Empty: the default of the agent.
    model             TEXT NOT NULL DEFAULT '',
    effort            TEXT NOT NULL DEFAULT '',
    -- Empty until the first `init` frame of the agent.
    native_session_id TEXT NOT NULL DEFAULT '',
    -- The sequence number of the newest stored event. 0: none yet.
    last_seq          INTEGER NOT NULL DEFAULT 0,
    -- How many times the journal lost its end at an open. A part of the
    -- epoch of the stream of the chat.
    cuts              INTEGER NOT NULL DEFAULT 0,
    created_ms        INTEGER NOT NULL,
    -- The time of the newest record of the journal.
    active_ms         INTEGER NOT NULL
) STRICT;

CREATE INDEX chat_workspace ON chat (workspace_id);

-- One row for each turn, written when the turn starts: where its `turn` note
-- is in the journal, and the state of the decoder before that note.
CREATE TABLE chat_turn (
    chat_id         TEXT NOT NULL REFERENCES chat (chat_id) ON DELETE CASCADE,
    -- From 1.
    turn_no         INTEGER NOT NULL,
    turn_id         TEXT NOT NULL,
    -- The sequence number of the first stored event of the turn.
    first_seq       INTEGER NOT NULL,
    segment         INTEGER NOT NULL,
    "offset"        INTEGER NOT NULL,
    decoder_version INTEGER NOT NULL,
    -- JSON, the text that the decoder gave.
    decoder_state   TEXT NOT NULL,
    PRIMARY KEY (chat_id, turn_no)
) STRICT;

-- One row for each prompt that the engine accepted. The rows with the state
-- 'accepted' are the queue of the chat, in the order of their places.
CREATE TABLE chat_prompt (
    chat_id     TEXT NOT NULL REFERENCES chat (chat_id) ON DELETE CASCADE,
    prompt_id   TEXT NOT NULL,
    state       TEXT NOT NULL CHECK (state IN ('accepted', 'delivered', 'cancelled')),
    -- The place of the `prompt` note: the blocks are read from there.
    segment     INTEGER NOT NULL,
    "offset"    INTEGER NOT NULL,
    accepted_ms INTEGER NOT NULL,
    PRIMARY KEY (chat_id, prompt_id)
) STRICT;

-- The three usage tables are derived from the journals and hold no content
-- (ARCHITECTURE.md section 21). They point at no other table: a row can
-- outlive its chat. NULL: the agent did not report the value. Never 0 for that.

-- One row for each turn and each model.
CREATE TABLE usage_turn (
    chat_id           TEXT NOT NULL,
    turn_id           TEXT NOT NULL,
    model             TEXT NOT NULL,
    ts_ms             INTEGER NOT NULL,
    organization_id   TEXT NOT NULL,
    workspace_id      TEXT NOT NULL,
    agent             TEXT NOT NULL,
    agent_version     TEXT NOT NULL,
    account           TEXT NOT NULL,
    -- NULL in part 3: a sub-agent has no row of its own.
    subagent_of       TEXT,
    input_new         INTEGER,
    cache_read        INTEGER,
    cache_write       INTEGER,
    output            INTEGER,
    reasoning         INTEGER,
    cost_reported_usd REAL,
    duration_ms       INTEGER,
    -- 'completed', 'interrupted', 'failed' or 'max_turns'.
    status            TEXT NOT NULL,
    -- The place of the `result` frame in the journal of the chat.
    segment           INTEGER NOT NULL,
    "offset"          INTEGER NOT NULL,
    PRIMARY KEY (chat_id, turn_id, model)
) STRICT;

CREATE INDEX usage_turn_ts ON usage_turn (ts_ms);

-- One row for each tool call that ended.
CREATE TABLE tool_call (
    chat_id      TEXT NOT NULL,
    turn_id      TEXT NOT NULL,
    item_id      TEXT NOT NULL,
    ts_ms        INTEGER NOT NULL,
    -- The name of the tool, for example 'Write'.
    tool         TEXT NOT NULL,
    -- 'builtin', or 'mcp:<server>'.
    source       TEXT NOT NULL,
    -- NULL: the start of the call was not seen.
    duration_ms  INTEGER,
    -- 'completed', 'failed', 'declined' or 'cancelled'.
    status       TEXT NOT NULL,
    -- NULL: the call asked for no approval. Else 'allow_once', 'deny',
    -- 'expired' or 'cancelled'.
    approval     TEXT,
    input_bytes  INTEGER NOT NULL,
    output_bytes INTEGER NOT NULL,
    PRIMARY KEY (chat_id, item_id)
) STRICT;

CREATE INDEX tool_call_ts ON tool_call (ts_ms);

-- One row for each window of each sample of a limit.
CREATE TABLE limit_sample (
    ts_ms        INTEGER NOT NULL,
    account      TEXT NOT NULL,
    agent        TEXT NOT NULL,
    -- The native name of the window, for example 'seven_day'.
    "window"     TEXT NOT NULL,
    used_percent REAL,
    -- NULL: not reported.
    resets_at_ms INTEGER,
    status       TEXT NOT NULL,
    -- 'event' for a frame of the agent.
    source       TEXT NOT NULL,
    -- 'event' in this version. The limit probe adds 'turn_start' and 'turn_end'.
    "trigger"    TEXT NOT NULL,
    -- NULL: a sample of no chat.
    chat_id      TEXT,
    turn_id      TEXT,
    PRIMARY KEY (account, agent, "window", ts_ms, source)
) STRICT;

CREATE INDEX limit_sample_chat ON limit_sample (chat_id);

-- One row for each checkpoint of a workspace. The commit itself is in the
-- git folder of the project, under refs/bastion/cp/<workspace_id>/<n>.
CREATE TABLE checkpoint (
    workspace_id TEXT NOT NULL REFERENCES workspace (workspace_id) ON DELETE CASCADE,
    -- From 1.
    n            INTEGER NOT NULL,
    commit_id    TEXT NOT NULL,
    -- The commit that HEAD named when the checkpoint was made.
    head_id      TEXT NOT NULL,
    branch       TEXT NOT NULL,
    -- The number of CheckpointKind of the schema.
    kind         INTEGER NOT NULL,
    -- Empty: a checkpoint of no turn.
    turn_id      TEXT NOT NULL DEFAULT '',
    created_ms   INTEGER NOT NULL,
    -- A JSON array of {"path": text, "bytes": number}.
    skipped      TEXT NOT NULL,
    PRIMARY KEY (workspace_id, n)
) STRICT;
