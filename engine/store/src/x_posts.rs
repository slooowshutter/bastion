//! Card E1801. The tables `x_post`, `x_media`, `x_folder` and
//! `x_post_folder`: the posts bookmarked on X, their media and their
//! folders (CONTRACTS-18.md sections 4 and 9). Migration `0025_part18.sql`
//! makes them.
//!
//! The engine reads X and decides; the store keeps what it is given. A post
//! as X sent it is written once and never changed: only the state of its
//! media moves, and the owner's marks, read and category (section 11).

use bastion_protocol::pb;
use rusqlite::{OptionalExtension, params};

use crate::{Result, Store};

/// A medium is `failed` after this many downloads that did not work, one
/// for each sync (CONTRACTS-18.md 4.5).
const MEDIA_TRIES: i64 = 3;

/// One post as the sync stores it (4.2), with its own media.
#[derive(Debug, Clone)]
pub struct XPostRow {
    pub post_id: String,
    pub seq: i64,
    /// `{"data": …, "includes": …}`.
    pub json: String,
    pub author_username: String,
    pub author_name: String,
    /// The long text when there is one.
    pub text: String,
    pub saved_ms: i64,
    /// In their order in the post.
    pub media: Vec<XMediaRow>,
}

/// One medium of a post, as the sync stores it or as it waits for its
/// download (4.5).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct XMediaRow {
    pub post_id: String,
    pub media_key: String,
    /// `photo`, `video` or `animated_gif`.
    pub kind: String,
    /// The address to download; may be empty or not allowed.
    pub url: String,
    /// A video's picture. Empty: none.
    pub preview_url: String,
}

/// A stored medium on the disk of the host: the names of its files under
/// `state/x-media/` and the size of the first.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct XMediaFile {
    pub file: String,
    /// Empty: none.
    pub preview_file: String,
    pub bytes: u64,
}

impl Store {
    /// The posts in the store.
    pub fn x_post_count(&self) -> Result<u32> {
        Ok(self.conn().query_row("SELECT count(*) FROM x_post", [], |row| row.get(0))?)
    }

    /// The highest `seq`. `None`: no post.
    pub fn x_top_seq(&self) -> Result<Option<i64>> {
        Ok(self.conn().query_row("SELECT max(seq) FROM x_post", [], |row| row.get(0))?)
    }

    pub fn has_x_post(&self, post_id: &str) -> Result<bool> {
        Ok(self
            .conn()
            .query_row("SELECT 1 FROM x_post WHERE post_id = ?1", [post_id], |_| Ok(()))
            .optional()?
            .is_some())
    }

    /// Writes `post` and its media, `waiting`, in one transaction. A
    /// `post_id` that is stored changes nothing, and the answer is false.
    pub fn add_x_post(&self, post: &XPostRow) -> Result<bool> {
        let tx = self.conn().unchecked_transaction()?;
        let added = tx.execute(
            "INSERT INTO x_post (post_id, seq, json, author_username, author_name, text, saved_ms)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7) ON CONFLICT (post_id) DO NOTHING",
            params![
                post.post_id,
                post.seq,
                post.json,
                post.author_username,
                post.author_name,
                post.text,
                post.saved_ms
            ],
        )?;
        if added == 0 {
            return Ok(false);
        }
        for (place, media) in post.media.iter().enumerate() {
            tx.execute(
                "INSERT INTO x_media (post_id, media_key, place, kind, url, preview_url)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6) ON CONFLICT DO NOTHING",
                params![
                    post.post_id,
                    media.media_key,
                    place as i64,
                    media.kind,
                    media.url,
                    media.preview_url
                ],
            )?;
        }
        tx.commit()?;
        Ok(true)
    }

    /// The posts with `seq` below `before_seq` (0: from the newest), only
    /// those linked to `folder_id` when it is not empty, highest `seq`
    /// first, each with its folders and media (4.6). The list stops before
    /// the first post that would take the encoded posts above `max_bytes`
    /// (the first post always comes); the bool says that posts are left.
    pub fn list_x_posts(&self, before_seq: i64, folder_id: &str, max_bytes: usize) -> Result<(Vec<pb::XPost>, bool)> {
        self.list_x_posts_filtered(before_seq, folder_id, "", false, max_bytes)
    }

    /// As `list_x_posts`, and only the posts of `category` when it is not
    /// empty (its case ignored), and only those not read when `unread`
    /// (11.2).
    pub fn list_x_posts_filtered(
        &self,
        before_seq: i64,
        folder_id: &str,
        category: &str,
        unread: bool,
        max_bytes: usize,
    ) -> Result<(Vec<pb::XPost>, bool)> {
        let before = if before_seq == 0 { i64::MAX } else { before_seq };
        let mut statement = self.conn().prepare(
            "SELECT post_id, json, saved_ms, seq, read_ms, category FROM x_post
             WHERE seq < ?1 AND (?2 = '' OR post_id IN (SELECT post_id FROM x_post_folder WHERE folder_id = ?2))
               AND (?3 = '' OR category = ?3 COLLATE NOCASE) AND (NOT ?4 OR read_ms = 0)
             ORDER BY seq DESC",
        )?;
        let mut rows = statement.query(params![before, folder_id, category, unread])?;
        let (mut posts, mut bytes) = (Vec::new(), 0usize);
        while let Some(row) = rows.next()? {
            let post = self.x_post_of(row)?;
            // What the post adds to the encoded `XPosts`: its tag, its length and its bytes.
            let adds = prost::encoding::message::encoded_len(1, &post);
            if bytes + adds > max_bytes && !posts.is_empty() {
                return Ok((posts, true));
            }
            bytes += adds;
            posts.push(post);
        }
        Ok((posts, false))
    }

    /// The post `post_id`, with its folders and media. `None`: not stored.
    pub fn x_post(&self, post_id: &str) -> Result<Option<pb::XPost>> {
        let mut statement = self
            .conn()
            .prepare("SELECT post_id, json, saved_ms, seq, read_ms, category FROM x_post WHERE post_id = ?1")?;
        let mut rows = statement.query([post_id])?;
        rows.next()?.map(|row| self.x_post_of(row)).transpose()
    }

    /// A row of `post_id, json, saved_ms, seq, read_ms, category` as a post.
    fn x_post_of(&self, row: &rusqlite::Row<'_>) -> Result<pb::XPost> {
        let post_id: String = row.get(0)?;
        Ok(pb::XPost {
            folder_ids: self.x_folders_of(&post_id)?,
            media: self.x_media_of(&post_id)?,
            post_id,
            json: row.get(1)?,
            saved_ms: row.get(2)?,
            seq: row.get(3)?,
            read_ms: row.get(4)?,
            category: row.get(5)?,
        })
    }

    /// Marks the post read at `now_ms` (a post read already keeps its
    /// time), or not read (11.3). False: no such post.
    pub fn mark_x_post_read(&self, post_id: &str, read: bool, now_ms: i64) -> Result<bool> {
        let changed = self.conn().execute(
            "UPDATE x_post SET read_ms = CASE WHEN ?2 THEN CASE WHEN read_ms = 0 THEN ?3 ELSE read_ms END ELSE 0 END
             WHERE post_id = ?1",
            params![post_id, read, now_ms],
        )?;
        Ok(changed > 0)
    }

    /// Files the post in `category`, already trimmed and checked; a category
    /// in use whose name differs only in case keeps its spelling (11.3).
    /// Empty takes the post out of its category. False: no such post.
    pub fn set_x_post_category(&self, post_id: &str, category: &str) -> Result<bool> {
        let changed = self.conn().execute(
            "UPDATE x_post SET category = coalesce(
                (SELECT category FROM x_post WHERE ?2 <> '' AND category = ?2 COLLATE NOCASE AND post_id <> ?1 LIMIT 1), ?2)
             WHERE post_id = ?1",
            params![post_id, category],
        )?;
        Ok(changed > 0)
    }

    /// Every category in use, by name with its case ignored, with its posts
    /// and those not read (11.2).
    pub fn x_categories(&self) -> Result<Vec<pb::XCategory>> {
        let mut statement = self.conn().prepare(
            "SELECT category, count(*), sum(read_ms = 0) FROM x_post WHERE category <> ''
             GROUP BY category ORDER BY category COLLATE NOCASE, category",
        )?;
        Ok(statement
            .query_map([], |row| {
                Ok(pb::XCategory {
                    name: row.get(0)?,
                    count: row.get(1)?,
                    unread: row.get(2)?,
                })
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The posts not read yet.
    pub fn x_unread_count(&self) -> Result<u32> {
        Ok(self
            .conn()
            .query_row("SELECT count(*) FROM x_post WHERE read_ms = 0", [], |row| row.get(0))?)
    }

    /// The folders of the post, by ID.
    fn x_folders_of(&self, post_id: &str) -> Result<Vec<String>> {
        let mut statement = self
            .conn()
            .prepare("SELECT folder_id FROM x_post_folder WHERE post_id = ?1 ORDER BY folder_id")?;
        Ok(statement
            .query_map([post_id], |row| row.get(0))?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The media of the post, in their order.
    fn x_media_of(&self, post_id: &str) -> Result<Vec<pb::XMedia>> {
        let mut statement = self
            .conn()
            .prepare("SELECT media_key, state, bytes FROM x_media WHERE post_id = ?1 ORDER BY place")?;
        Ok(statement
            .query_map([post_id], |row| {
                Ok(pb::XMedia {
                    media_key: row.get(0)?,
                    state: row.get(1)?,
                    bytes: row.get::<_, i64>(2)?.max(0) as u64,
                })
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// Every folder by name, each with the count of its posts that are in
    /// the store (a link before its post does not count yet).
    pub fn x_folders(&self) -> Result<Vec<pb::XFolder>> {
        let mut statement = self.conn().prepare(
            "SELECT f.folder_id, f.name,
                (SELECT count(*) FROM x_post_folder l JOIN x_post p ON p.post_id = l.post_id WHERE l.folder_id = f.folder_id)
             FROM x_folder f ORDER BY f.name COLLATE NOCASE, f.folder_id",
        )?;
        Ok(statement
            .query_map([], |row| {
                Ok(pb::XFolder {
                    folder_id: row.get(0)?,
                    name: row.get(1)?,
                    count: row.get(2)?,
                })
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The folders as X lists them now, `(folder_id, name)` (4.4 step 1):
    /// each is written or renamed, and a folder that is not listed is
    /// removed with its links, in one transaction.
    pub fn set_x_folders(&self, folders: &[(String, String)]) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        for (folder_id, name) in folders {
            tx.execute(
                "INSERT INTO x_folder (folder_id, name) VALUES (?1, ?2)
                 ON CONFLICT (folder_id) DO UPDATE SET name = excluded.name",
                params![folder_id, name],
            )?;
        }
        let stored: Vec<String> = tx
            .prepare("SELECT folder_id FROM x_folder")?
            .query_map([], |row| row.get(0))?
            .collect::<std::result::Result<_, _>>()?;
        for gone in stored.iter().filter(|stored| !folders.iter().any(|(listed, _)| listed == *stored)) {
            tx.execute("DELETE FROM x_post_folder WHERE folder_id = ?1", [gone])?;
            tx.execute("DELETE FROM x_folder WHERE folder_id = ?1", [gone])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// True when the folder has a link to a post (4.4 step 2: not its first read).
    pub fn x_folder_has_links(&self, folder_id: &str) -> Result<bool> {
        Ok(self
            .conn()
            .query_row("SELECT 1 FROM x_post_folder WHERE folder_id = ?1 LIMIT 1", [folder_id], |_| Ok(()))
            .optional()?
            .is_some())
    }

    pub fn x_folder_has_post(&self, folder_id: &str, post_id: &str) -> Result<bool> {
        Ok(self
            .conn()
            .query_row(
                "SELECT 1 FROM x_post_folder WHERE folder_id = ?1 AND post_id = ?2",
                params![folder_id, post_id],
                |_| Ok(()),
            )
            .optional()?
            .is_some())
    }

    /// Links the posts to the folder, in one transaction. A post need not be
    /// in the store (4.4 step 3); a link that exists stays as it is.
    pub fn link_x_posts(&self, folder_id: &str, post_ids: &[String]) -> Result<()> {
        let tx = self.conn().unchecked_transaction()?;
        for post_id in post_ids {
            tx.execute(
                "INSERT INTO x_post_folder (folder_id, post_id) VALUES (?1, ?2) ON CONFLICT DO NOTHING",
                params![folder_id, post_id],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    /// The media that wait for their download, the newest posts first, each
    /// post's in their order.
    pub fn waiting_x_media(&self) -> Result<Vec<XMediaRow>> {
        let mut statement = self.conn().prepare(
            "SELECT m.post_id, m.media_key, m.kind, m.url, m.preview_url FROM x_media m JOIN x_post p ON p.post_id = m.post_id
             WHERE m.state = 'waiting' ORDER BY p.seq DESC, m.place",
        )?;
        Ok(statement
            .query_map([], |row| {
                Ok(XMediaRow {
                    post_id: row.get(0)?,
                    media_key: row.get(1)?,
                    kind: row.get(2)?,
                    url: row.get(3)?,
                    preview_url: row.get(4)?,
                })
            })?
            .collect::<std::result::Result<Vec<_>, _>>()?)
    }

    /// The medium is on the disk: `stored`, with its files and size.
    pub fn x_media_stored(&self, post_id: &str, media_key: &str, file: &XMediaFile) -> Result<()> {
        let bytes =
            i64::try_from(file.bytes).map_err(|_| crate::StoreError::Invalid(format!("x_media.bytes does not fit: {}", file.bytes)))?;
        self.conn().execute(
            "UPDATE x_media SET state = 'stored', file = ?3, preview_file = ?4, bytes = ?5 WHERE post_id = ?1 AND media_key = ?2",
            params![post_id, media_key, file.file, file.preview_file, bytes],
        )?;
        Ok(())
    }

    /// The medium is above `X_MEDIA_MAX_BYTES`: `too_large`, never tried again.
    pub fn x_media_too_large(&self, post_id: &str, media_key: &str) -> Result<()> {
        self.conn().execute(
            "UPDATE x_media SET state = 'too_large' WHERE post_id = ?1 AND media_key = ?2",
            params![post_id, media_key],
        )?;
        Ok(())
    }

    /// The address of the medium is not one to download: `failed` at once.
    pub fn x_media_failed(&self, post_id: &str, media_key: &str) -> Result<()> {
        self.conn().execute(
            "UPDATE x_media SET state = 'failed' WHERE post_id = ?1 AND media_key = ?2",
            params![post_id, media_key],
        )?;
        Ok(())
    }

    /// One download of the medium did not work: one try more, and `failed`
    /// at the third.
    pub fn x_media_try_failed(&self, post_id: &str, media_key: &str) -> Result<()> {
        self.conn().execute(
            "UPDATE x_media SET tries = tries + 1, state = CASE WHEN tries + 1 >= ?3 THEN 'failed' ELSE state END
             WHERE post_id = ?1 AND media_key = ?2",
            params![post_id, media_key, MEDIA_TRIES],
        )?;
        Ok(())
    }

    /// The files of a `stored` medium of any post. `None`: not stored.
    pub fn x_media_file(&self, media_key: &str) -> Result<Option<XMediaFile>> {
        Ok(self
            .conn()
            .query_row(
                "SELECT file, preview_file, bytes FROM x_media WHERE media_key = ?1 AND state = 'stored' LIMIT 1",
                [media_key],
                |row| {
                    Ok(XMediaFile {
                        file: row.get(0)?,
                        preview_file: row.get(1)?,
                        bytes: row.get::<_, i64>(2)?.max(0) as u64,
                    })
                },
            )
            .optional()?)
    }
}
