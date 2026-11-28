-- To-do 23 (CONTRACTS-6.md 9.4): a chat that waits at a limit continues by
-- itself after the reset. Stored as given: 'on', 'off', or '' (on).
ALTER TABLE organization ADD COLUMN continue_at_reset TEXT NOT NULL DEFAULT 'on';
-- The chat's own choice, from the switch of its limit line: 'on', 'off', or
-- '' (the choice of its organization).
ALTER TABLE chat ADD COLUMN continue_at_reset TEXT NOT NULL DEFAULT '';
