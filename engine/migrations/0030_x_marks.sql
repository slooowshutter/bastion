-- CONTRACTS-18.md section 11 (4 Dec 2026). Additive: the owner's marks on a
-- post from X. The post as X sent it still never changes.
ALTER TABLE x_post ADD COLUMN read_ms INTEGER NOT NULL DEFAULT 0;   -- 0: not read
ALTER TABLE x_post ADD COLUMN category TEXT NOT NULL DEFAULT '';    -- empty: none
