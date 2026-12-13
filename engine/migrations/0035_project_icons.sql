-- Part 32 (CONTRACTS-32.md section 11): the icon of a project. Additive.
-- 0033 is part 30's and 0034 part 31's: this file runs after whichever of
-- them merged before it.
CREATE TABLE project_icon (
    project_id TEXT PRIMARY KEY NOT NULL REFERENCES project (project_id) ON DELETE CASCADE,
    pick       TEXT NOT NULL DEFAULT '',
    source     TEXT NOT NULL DEFAULT '',
    image      BLOB NOT NULL DEFAULT x'',
    looked_ms  INTEGER NOT NULL DEFAULT 0
) STRICT;
