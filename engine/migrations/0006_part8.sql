-- The store of part 8 (CONTRACTS-8.md 10.1): the moves of workspaces between
-- hosts. A file that ran once is never changed.
--
-- This file uses no table of another part but `workspace`. The list
-- MIGRATIONS of the store is in the order of the merges (CONTRACTS-4.md 4.1):
-- this file comes after 0007_part7.sql, and its place there, not its file
-- number, is its version.
--
-- The state MOVING (8) holds its port block: the unique index
-- `workspace_port` (state NOT IN (4, 6)) stays as it is.

-- MOVED: the `Welcome.host_id` of the host that holds the workspace now.
ALTER TABLE workspace ADD COLUMN moved_to_host_id TEXT NOT NULL DEFAULT '';
-- MOVED: when it moved. 0: it did not.
ALTER TABLE workspace ADD COLUMN moved_ms INTEGER NOT NULL DEFAULT 0;
-- The `Welcome.host_id` of the host that it came from by its last move.
ALTER TABLE workspace ADD COLUMN came_from_host_id TEXT NOT NULL DEFAULT '';
-- MOVING: the move that runs. Empty otherwise.
ALTER TABLE workspace ADD COLUMN move_id TEXT NOT NULL DEFAULT '';

-- One move of one workspace, on one side. The source writes its row at
-- step 1 of `move_out_prepare`, the target at `move_in_begin` with no lack.
-- Not a foreign key to `workspace`: a target has no workspace row until
-- step 7 of `move_in_finish`.
CREATE TABLE move (
    move_id         TEXT PRIMARY KEY NOT NULL,
    workspace_id    TEXT NOT NULL,
    side            TEXT NOT NULL CHECK (side IN ('out', 'in')),
    -- The encoded MoveManifest. Empty on the source until step 5 of prepare.
    manifest        BLOB NOT NULL DEFAULT x'',
    -- Source: the shared folders that travel, as a JSON array.
    include_shared  TEXT NOT NULL DEFAULT '[]',
    -- Source: the `Welcome.host_id` of the target.
    target_host_id  TEXT NOT NULL DEFAULT '',
    -- Target: the organization and the chosen project of `move_in_begin`.
    organization_id TEXT NOT NULL DEFAULT '',
    project_id      TEXT NOT NULL DEFAULT '',
    state           TEXT NOT NULL CHECK (state IN ('open', 'finished', 'cancelled')),
    created_ms      INTEGER NOT NULL,
    -- When it was finished or cancelled. NULL while open.
    done_ms         INTEGER
) STRICT;

-- One open move of a workspace on each side.
CREATE UNIQUE INDEX move_open ON move (workspace_id, side) WHERE state = 'open';
