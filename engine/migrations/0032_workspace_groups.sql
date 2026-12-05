-- CONTRACTS-2.md 6.8 (5 Dec 2026): the owner's groups of workspaces, across
-- every project. Additive. 0031 is held by a part of another workspace.
CREATE TABLE workspace_group (
    group_id   TEXT PRIMARY KEY,
    name       TEXT NOT NULL,
    glyph      TEXT NOT NULL DEFAULT '',
    color      TEXT NOT NULL DEFAULT '',
    position   INTEGER NOT NULL,
    created_ms INTEGER NOT NULL
) STRICT;
-- Empty: no group. No foreign key: a group that is removed empties the
-- column of its workspaces in the same transaction (the store does it).
ALTER TABLE workspace ADD COLUMN group_id TEXT NOT NULL DEFAULT '';
