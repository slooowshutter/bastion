-- The store of part 4 (CONTRACTS-4.md section 4): outside MCP servers and
-- their tools, the tool profile, the built-in tools that each agent family
-- reported, sub-agents, the devices of the device tool, and the parent of a
-- nested chat. A file that ran once is never changed.
--
-- This file uses only tables of 0001_part2.sql and 0002_part3.sql. It does
-- not depend on 0004_part5.sql, and 0004 does not depend on it: the list
-- MIGRATIONS of the store is in the order of the merges, so the part that
-- merges second appends its file at the end (CONTRACTS-4.md 4.1).
--
-- No column holds a secret. Secrets are in the protected store (section 7).

-- One outside MCP server of this host.
CREATE TABLE mcp_server (
    server_id          TEXT PRIMARY KEY NOT NULL,
    -- a-z, 0-9 and '-', the first a letter. The first part of a hub name.
    name               TEXT NOT NULL UNIQUE,
    transport          TEXT NOT NULL CHECK (transport IN ('stdio', 'http')),
    -- stdio: the program and its arguments, a JSON list of texts.
    command            TEXT NOT NULL DEFAULT '[]',
    -- stdio: the names of the environment variables, a JSON list of texts.
    -- Their values are secrets.
    env_names          TEXT NOT NULL DEFAULT '[]',
    -- http: the URL.
    url                TEXT NOT NULL DEFAULT '',
    auth               TEXT NOT NULL CHECK (auth IN ('none', 'header', 'oauth')),
    -- header: the name of the header. Its value is a secret.
    header_name        TEXT NOT NULL DEFAULT '',
    enabled            INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    -- oauth: the issuer of the authorization server of the last login, and
    -- the redirect URI that its client was registered with. The client
    -- itself (its ID and a secret, if any) is in the protected store.
    oauth_issuer       TEXT NOT NULL DEFAULT '',
    oauth_redirect_uri TEXT NOT NULL DEFAULT '',
    created_ms         INTEGER NOT NULL
) STRICT;

-- The tools of the last `tools/list` of a server, in its order. Kept so that
-- the tools panel can show the tools of a server that is not connected.
CREATE TABLE mcp_tool (
    server_id    TEXT NOT NULL REFERENCES mcp_server (server_id) ON DELETE CASCADE,
    -- From 0: the place in the list of the server.
    position     INTEGER NOT NULL,
    -- The name that the server gave.
    tool         TEXT NOT NULL,
    -- The name of the hub, without `mcp__pitwall__` (CONTRACTS-4.md 5.1).
    -- NULL: the tool is left out of the hub (an empty name, or a clash).
    -- UNIQUE below allows many NULLs.
    hub_name     TEXT,
    description  TEXT NOT NULL DEFAULT '',
    -- The JSON of `inputSchema`, as the server gave it.
    input_schema TEXT NOT NULL,
    -- 1 when the server gave `annotations.readOnlyHint` true. Shown only.
    read_only    INTEGER NOT NULL DEFAULT 0 CHECK (read_only IN (0, 1)),
    listed_ms    INTEGER NOT NULL,
    PRIMARY KEY (server_id, tool),
    UNIQUE (server_id, hub_name)
) STRICT;

-- One entry of the tool profile. No row: the default (section 10.2).
CREATE TABLE tool_state (
    organization_id TEXT NOT NULL REFERENCES organization (organization_id) ON DELETE CASCADE,
    -- '': the entry of the organization. Else a workspace of it. No foreign
    -- key: the row of an organization entry has no workspace, and the rows of
    -- a deleted workspace are removed by the engine (section 4.2).
    workspace_id    TEXT NOT NULL DEFAULT '',
    -- 'builtin:<family>:<name>', 'hub:<hub name>' or 'server:<server name>'.
    key             TEXT NOT NULL,
    state           TEXT NOT NULL CHECK (state IN ('on', 'off', 'always')),
    changed_ms      INTEGER NOT NULL,
    PRIMARY KEY (organization_id, workspace_id, key)
) STRICT;

-- The built-in tools that an agent family reported last (section 10.3).
CREATE TABLE agent_tools (
    -- 'claude', 'codex' or 'opencode'.
    family      TEXT PRIMARY KEY NOT NULL,
    -- A JSON list of texts: the built-in tools, then the tools of the
    -- agent's own MCP servers ('mcp__<server>__<tool>').
    tools       TEXT NOT NULL,
    reported_ms INTEGER NOT NULL
) STRICT;

-- One sub-agent of an organization (section 12).
CREATE TABLE subagent (
    subagent_id     TEXT PRIMARY KEY NOT NULL,
    organization_id TEXT NOT NULL REFERENCES organization (organization_id) ON DELETE CASCADE,
    name            TEXT NOT NULL,
    family          TEXT NOT NULL CHECK (family IN ('claude', 'opencode')),
    description     TEXT NOT NULL,
    prompt          TEXT NOT NULL,
    -- '': the model of the chat.
    model           TEXT NOT NULL DEFAULT '',
    -- A JSON list of built-in tool names. '[]': all of them.
    tools           TEXT NOT NULL DEFAULT '[]',
    updated_ms      INTEGER NOT NULL,
    UNIQUE (organization_id, family, name)
) STRICT;

-- One device that turned the device tool on for this host (section 14).
CREATE TABLE device_tool (
    -- The device ID of its connection (CONTRACTS.md 11.2).
    device_id TEXT PRIMARY KEY NOT NULL,
    name      TEXT NOT NULL UNIQUE COLLATE NOCASE,
    paired_ms INTEGER NOT NULL,
    -- The last time it held its `device` stream. 0: never.
    seen_ms   INTEGER NOT NULL DEFAULT 0
) STRICT;

-- The chat whose `run_agent` call made this chat. '': a chat of the owner.
-- No foreign key: a chat row goes only with its workspace (part 3), and
-- both chats are in the same workspace.
ALTER TABLE chat ADD COLUMN parent_chat_id TEXT NOT NULL DEFAULT '';
