-- The store of part 6 (CONTRACTS-6.md section 7.1 and 9.2): the archive of a
-- workspace, and how a chat changes its account at a limit. A file that ran
-- once is never changed.

-- The number of the checkpoint of the archive. NULL: not archived.
ALTER TABLE workspace ADD COLUMN archive_checkpoint INTEGER;
-- The choices of the archive, as JSON. Written before step 4 of an archive:
-- a resume reads only them. NULL: none.
ALTER TABLE workspace ADD COLUMN archive_choices TEXT;
-- When the workspace was archived. NULL: it is not.
ALTER TABLE workspace ADD COLUMN archived_ms INTEGER;

-- 'automatic' or 'manual': the change of account of a chat at a limit.
ALTER TABLE organization ADD COLUMN account_change TEXT NOT NULL DEFAULT 'automatic';
