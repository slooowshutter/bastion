-- Part 18 (CONTRACTS-18.md section 9). Additive: posts bookmarked on X,
-- their media and folders, and the asks of Build it.
CREATE TABLE x_post (
    post_id TEXT PRIMARY KEY,          -- X's ID, digits
    seq INTEGER NOT NULL UNIQUE,       -- the order of the bookmark, higher is newer (4.1)
    json TEXT NOT NULL,                -- the post as X sent it (4.2)
    author_username TEXT NOT NULL,
    author_name TEXT NOT NULL,
    text TEXT NOT NULL,                -- the long text when there is one
    saved_ms INTEGER NOT NULL
);
CREATE TABLE x_media (
    post_id TEXT NOT NULL,
    media_key TEXT NOT NULL,
    place INTEGER NOT NULL,            -- its order in the post
    kind TEXT NOT NULL,                -- photo, video, animated_gif
    url TEXT NOT NULL,                 -- the address to download (4.5)
    preview_url TEXT NOT NULL DEFAULT '',
    state TEXT NOT NULL DEFAULT 'waiting'
        CHECK (state IN ('waiting', 'stored', 'too_large', 'failed')),
    file TEXT NOT NULL DEFAULT '',     -- its name under state/x-media/
    preview_file TEXT NOT NULL DEFAULT '',
    bytes INTEGER NOT NULL DEFAULT 0,
    tries INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (post_id, media_key)
);
CREATE INDEX x_media_state ON x_media (state);
CREATE TABLE x_folder (
    folder_id TEXT PRIMARY KEY,
    name TEXT NOT NULL
);
CREATE TABLE x_post_folder (
    folder_id TEXT NOT NULL,
    post_id TEXT NOT NULL,             -- may come before its post (4.4)
    PRIMARY KEY (folder_id, post_id)
);
CREATE TABLE ask (
    ask_id TEXT PRIMARY KEY,
    door TEXT NOT NULL CHECK (door IN ('x_post', 'idea')),
    source_id TEXT NOT NULL,
    source_title TEXT NOT NULL,
    project_id TEXT NOT NULL,
    agent TEXT NOT NULL,
    model TEXT NOT NULL,
    effort TEXT NOT NULL,
    note TEXT NOT NULL,
    device_id TEXT NOT NULL,
    created_ms INTEGER NOT NULL,
    state TEXT NOT NULL CHECK (state IN ('starting', 'started', 'failed')),
    problem TEXT NOT NULL DEFAULT '',
    workspace_id TEXT NOT NULL DEFAULT '',
    chat_id TEXT NOT NULL DEFAULT ''
);
CREATE INDEX ask_created ON ask (created_ms);
