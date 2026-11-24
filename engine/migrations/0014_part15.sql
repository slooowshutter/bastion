-- Part 15 (CONTRACTS-15.md 2.1). Additive: ideas that change, their link,
-- the mark of a shared idea, and their photos.
ALTER TABLE idea ADD COLUMN edited_ms INTEGER NOT NULL DEFAULT 0;
ALTER TABLE idea ADD COLUMN url TEXT NOT NULL DEFAULT '';
-- 1: the idea came from the share sheet. Its `source` is stored `typed` and
-- read `shared` (2.2).
ALTER TABLE idea ADD COLUMN shared INTEGER NOT NULL DEFAULT 0 CHECK (shared IN (0, 1));

-- A photo is sent before the idea that lists it, so it has no foreign key.
-- `place` is its position in the idea, NULL until a save lists it.
CREATE TABLE idea_photo (
  photo_id    TEXT PRIMARY KEY NOT NULL,
  idea_id     TEXT NOT NULL,
  place       INTEGER,
  media_type  TEXT NOT NULL CHECK (media_type IN ('image/jpeg')),
  width       INTEGER NOT NULL,
  height      INTEGER NOT NULL,
  data        BLOB NOT NULL,
  device_id   TEXT NOT NULL,
  saved_ms    INTEGER NOT NULL
);
CREATE INDEX idea_photo_by_idea ON idea_photo (idea_id, place);
-- The cleanup of 2.2 reads no bytes of a photo to find the old unplaced ones.
CREATE INDEX idea_photo_unplaced ON idea_photo (saved_ms) WHERE place IS NULL;
