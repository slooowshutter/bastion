-- The store of part 7 (CONTRACTS-7.md 12.2): the push token of each paired
-- phone. A file that ran once is never changed.
--
-- This file uses no table of another file. The list MIGRATIONS of the store
-- is in the order of the merges (CONTRACTS-4.md 4.1), so its place there,
-- not its file number, is its version.
--
-- A push token is not a secret of the owner: it lets Apple reach the app,
-- and only with the key of Apple, which is not in the store (7.5).

-- The device that registered it: one row for each device, replaced at each
-- `register_push`, removed by `remove_push`, by an answer of Apple that the
-- token is gone, and at a start for a device that is revoked or not in
-- devices.json.
CREATE TABLE push_target (
  device_id   TEXT PRIMARY KEY,
  token       TEXT NOT NULL,
  environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
  topic       TEXT NOT NULL,
  updated_ms  INTEGER NOT NULL
);
