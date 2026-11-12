-- The store of part 2 (CONTRACTS-2.md section 2). A file that ran once is
-- never changed: a change of the schema is a new file with the next number.

CREATE TABLE engine (
    key   TEXT PRIMARY KEY NOT NULL,
    value TEXT NOT NULL
) STRICT;

CREATE TABLE git_login (
    git_login_id TEXT PRIMARY KEY NOT NULL,
    name         TEXT NOT NULL UNIQUE COLLATE NOCASE,
    created_ms   INTEGER NOT NULL
) STRICT;

CREATE TABLE organization (
    organization_id TEXT PRIMARY KEY NOT NULL,
    name            TEXT NOT NULL UNIQUE COLLATE NOCASE,
    git_login_id    TEXT REFERENCES git_login (git_login_id),
    git_name        TEXT NOT NULL DEFAULT '',
    git_email       TEXT NOT NULL DEFAULT '',
    created_ms      INTEGER NOT NULL
) STRICT;

CREATE TABLE agent_account (
    account_id      TEXT PRIMARY KEY NOT NULL,
    organization_id TEXT NOT NULL REFERENCES organization (organization_id) ON DELETE CASCADE,
    agent           TEXT NOT NULL,
    name            TEXT NOT NULL,
    position        INTEGER NOT NULL,
    UNIQUE (organization_id, position)
) STRICT;

CREATE TABLE project (
    project_id      TEXT PRIMARY KEY NOT NULL,
    name            TEXT NOT NULL UNIQUE COLLATE NOCASE,
    organization_id TEXT NOT NULL REFERENCES organization (organization_id),
    -- 'git' or 'folder'.
    kind            TEXT NOT NULL CHECK (kind IN ('git', 'folder')),
    origin_url      TEXT NOT NULL DEFAULT '',
    -- The absolute path of the main folder. It never leaves the engine.
    main_path       TEXT NOT NULL UNIQUE,
    base_branch     TEXT NOT NULL,
    -- JSON arrays of text.
    copy_list       TEXT NOT NULL,
    shared_folders  TEXT NOT NULL,
    setup_command   TEXT NOT NULL DEFAULT '',
    -- The setup command that the owner approved on this host. A setup
    -- command with another text is typed into the Setup terminal and not
    -- entered (CONTRACTS-2.md section 6.1, step 7).
    setup_approved  TEXT NOT NULL DEFAULT '',
    rebuildable     TEXT NOT NULL,
    branch_prefix   TEXT NOT NULL DEFAULT '',
    created_ms      INTEGER NOT NULL
) STRICT;

-- Every workspace name that a project ever used. A row is never removed.
CREATE TABLE used_name (
    project_id TEXT NOT NULL REFERENCES project (project_id) ON DELETE CASCADE,
    name       TEXT NOT NULL,
    PRIMARY KEY (project_id, name)
) STRICT;

CREATE TABLE workspace (
    workspace_id      TEXT PRIMARY KEY NOT NULL,
    project_id        TEXT NOT NULL REFERENCES project (project_id),
    name              TEXT NOT NULL DEFAULT '',
    branch            TEXT NOT NULL DEFAULT '',
    start_ref         TEXT NOT NULL DEFAULT '',
    -- The number of WorkspaceState of the schema.
    state             INTEGER NOT NULL,
    -- The number of WorkspaceStep. 0: none.
    step              INTEGER NOT NULL DEFAULT 0,
    -- The number of ErrorCode. 0: no error.
    error_code        INTEGER NOT NULL DEFAULT 0,
    error_message     TEXT NOT NULL DEFAULT '',
    -- The first port of the block. 0: none yet.
    port_base         INTEGER NOT NULL DEFAULT 0,
    setup_terminal_id TEXT NOT NULL DEFAULT '',
    -- Part 3. 0 in part 2.
    checkpoint_seq    INTEGER NOT NULL DEFAULT 0,
    created_ms        INTEGER NOT NULL
) STRICT;

-- No two workspaces that hold a block have the same one. 4 is ARCHIVED and
-- 6 is MOVED: they give their block back.
CREATE UNIQUE INDEX workspace_port ON workspace (port_base) WHERE port_base != 0 AND state NOT IN (4, 6);
CREATE INDEX workspace_project ON workspace (project_id);

CREATE TABLE terminal (
    terminal_id  TEXT PRIMARY KEY NOT NULL,
    -- Empty: a terminal of no workspace.
    workspace_id TEXT NOT NULL DEFAULT '',
    name         TEXT NOT NULL DEFAULT '',
    folder       TEXT NOT NULL DEFAULT '',
    -- 1: `folder` came from a folder token. It is kept for a new shell and
    -- never sent to a client.
    folder_private INTEGER NOT NULL DEFAULT 0 CHECK (folder_private IN (0, 1)),
    -- The GitHub login whose terminal this is. Empty: none.
    git_login_id TEXT NOT NULL DEFAULT '',
    cols         INTEGER NOT NULL,
    rows         INTEGER NOT NULL,
    created_ms   INTEGER NOT NULL,
    restarts     INTEGER NOT NULL DEFAULT 0,
    -- 'running' or 'exited'.
    state        TEXT NOT NULL CHECK (state IN ('running', 'exited')),
    -- The process of the terminal: its ID plus its start time. 0: not known.
    pid          INTEGER NOT NULL DEFAULT 0,
    pid_start    INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE command_result (
    command_id TEXT PRIMARY KEY NOT NULL,
    at_ms      INTEGER NOT NULL,
    -- The bytes of the CommandResult message.
    result     BLOB NOT NULL
) STRICT;

CREATE INDEX command_result_at ON command_result (at_ms);

-- Written before the engine changes something on disk, and closed after.
CREATE TABLE intent (
    intent_id  TEXT PRIMARY KEY NOT NULL,
    -- Part 2 writes 'create_workspace'.
    kind       TEXT NOT NULL,
    -- The workspace or the project.
    subject_id TEXT NOT NULL,
    step       INTEGER NOT NULL DEFAULT 0,
    created_ms INTEGER NOT NULL,
    -- NULL while the work runs.
    done_ms    INTEGER
) STRICT;

CREATE INDEX intent_open ON intent (subject_id) WHERE done_ms IS NULL;
