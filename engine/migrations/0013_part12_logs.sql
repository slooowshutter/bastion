-- Part 12 (CONTRACTS-12.md 10.2): the log level and the retention of
-- each kind of log.

CREATE TABLE log_setting (
  key   TEXT PRIMARY KEY NOT NULL,
  value TEXT NOT NULL
);
