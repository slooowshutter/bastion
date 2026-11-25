-- To-do 23 (CONTRACTS-6.md 9.4): a chat that waits at a limit continues by
-- itself after the reset. Stored as given: 'on', 'off', or '' (on).
ALTER TABLE organization ADD COLUMN continue_at_reset TEXT NOT NULL DEFAULT 'on';
