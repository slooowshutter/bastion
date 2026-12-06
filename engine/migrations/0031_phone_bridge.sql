-- Part 26 (CONTRACTS-26.md section 5): paired phones registered for Phone Bridge.
CREATE TABLE phone_bridge (
    device_id TEXT PRIMARY KEY,
    name TEXT NOT NULL COLLATE NOCASE UNIQUE,
    capabilities TEXT NOT NULL,
    paired_ms INTEGER NOT NULL,
    seen_ms INTEGER NOT NULL
);
