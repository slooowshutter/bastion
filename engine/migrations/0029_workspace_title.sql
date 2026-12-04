-- CONTRACTS-2.md 6.7 (2 Dec 2026): the title of a workspace. Additive.
-- The title that a small model made from the first message of its first
-- chat, once. Empty: none yet.
ALTER TABLE workspace ADD COLUMN title TEXT NOT NULL DEFAULT '';
-- The owner's title (`rename_workspace`). Empty: none. It wins over `title`.
ALTER TABLE workspace ADD COLUMN owner_title TEXT NOT NULL DEFAULT '';
