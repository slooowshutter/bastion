-- The store of part 5 (CONTRACTS-5.md section 21): the registry of agents,
-- the capabilities of a chat, and what the owner allowed or was told about
-- a workspace. A file that ran once is never changed.

-- One entry of the registry (CONTRACTS-5.md 3.1). No column holds an
-- address or a key.
CREATE TABLE agent (
    agent_id   TEXT PRIMARY KEY NOT NULL,
    -- 'claude', 'codex' or 'acp'. It never changes.
    kind       TEXT NOT NULL,
    -- '' or 'opencode'.
    flavor     TEXT NOT NULL DEFAULT '',
    name       TEXT NOT NULL,
    -- The program and its first arguments, as a JSON list of texts.
    command    TEXT NOT NULL,
    -- The variables, as a JSON list of [name, value].
    env        TEXT NOT NULL DEFAULT '[]',
    -- The model provider of the agent's own setup. '': none.
    provider   TEXT NOT NULL DEFAULT '',
    -- The models of that provider, as a JSON list of texts.
    models     TEXT NOT NULL DEFAULT '[]',
    -- 1 for the three entries that the engine makes (3.2).
    built_in   INTEGER NOT NULL DEFAULT 0,
    position   INTEGER NOT NULL,
    created_ms INTEGER NOT NULL
) STRICT;

-- The names of 3.6 that the app may show for this chat, as a JSON list. A
-- row of part 3 gets the list of `claude` at the first start of the engine
-- after this file (rule 3 of section 21).
ALTER TABLE chat ADD COLUMN capabilities TEXT NOT NULL DEFAULT '[]';

-- The digest (5.10 rule 6, 64 hex characters) of the project's own config
-- of that agent that the owner allowed in this workspace. NULL: none.
ALTER TABLE workspace ADD COLUMN codex_config_ok TEXT;
ALTER TABLE workspace ADD COLUMN opencode_config_ok TEXT;
ALTER TABLE workspace ADD COLUMN claude_config_ok TEXT;
-- The relative paths that 5.7 rule 8 reported, as a JSON list.
ALTER TABLE workspace ADD COLUMN nested_reported TEXT NOT NULL DEFAULT '[]';
