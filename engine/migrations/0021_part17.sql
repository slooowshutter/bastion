-- Part 17 (CONTRACTS-17.md 7.5). Additive: the owner's answers to the test
-- items that an agent wrote in a workspace's `.context/review.json`.
CREATE TABLE test_answer (
    workspace_id TEXT NOT NULL,
    item_id TEXT NOT NULL,
    answer INTEGER NOT NULL,          -- TestAnswer
    note TEXT NOT NULL DEFAULT '',    -- with DOES_NOT_WORK
    title TEXT NOT NULL DEFAULT '',   -- of the item when answered (7.4 rule 3)
    url TEXT NOT NULL DEFAULT '',
    answered_ms INTEGER NOT NULL,
    later_until_ms INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (workspace_id, item_id)
);
