-- Part 11 (CONTRACTS-11.md 9.4): the servers the owner turned off or on
-- in Bastion, for each agent and account.

CREATE TABLE agent_server_choice (
  agent      TEXT NOT NULL,
  account    TEXT NOT NULL,
  server     TEXT NOT NULL,
  off        INTEGER NOT NULL CHECK (off IN (0, 1)),
  changed_ms INTEGER NOT NULL,
  PRIMARY KEY (agent, account, server)
);
