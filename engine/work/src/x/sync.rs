//! The sync of the bookmarks (CONTRACTS-18.md 4.1) and what is kept of a
//! post (4.2).
//!
//! A walk reads the bookmarks newest first and stores each new post as soon
//! as it is read. The first sync reads pages of `X_FIRST_PAGE` to the end;
//! a later one reads one post at a time and stops at the first post it
//! has. A walk that stops early (a 429, the time, X out of reach, a 401) is
//! kept in `x.json` and the next sync goes on with it before it reads the
//! newest, so a stop loses nothing. When X refuses the place where the
//! first sync stopped (a 400), the first sync reads again from the newest,
//! after the newest posts, passing the posts it has.

use std::collections::{HashMap, HashSet};

use bastion_core::EngineError;
use bastion_core::limits::{X_FIRST_PAGE, X_POST_JSON_MAX_BYTES};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_store::x_posts::{XMediaRow, XPostRow};
use serde_json::{Map, Value, json};
use tokio::time::Instant;

use super::account::{Walk, XFile};
use super::api::{self, Failure, SIGN_IN_AGAIN};
use super::{NOT_SIGNED_IN, Setup};
use crate::engine::{Engine, failed, now_ms};

/// Room in `seq` for the posts of one walk: a new walk starts this far above
/// every stored `seq` and gives each post one less than the one before, so
/// X's order holds inside a walk and every walk is above those before it
/// (4.1 point 4). No walk reads this many posts.
const WALK_SEQ_ROOM: i64 = 1 << 32;

/// The keys of the posts in `includes`, by the new and the old names (4.3).
const POST_KEYS: [&str; 2] = ["posts", "tweets"];

/// One sync as it runs.
struct Run {
    setup: Setup,
    deadline: Instant,
    references: References,
    new_posts: u32,
    reads: u32,
    problem: String,
    /// The walk that stopped early, when it has a place to go on from.
    resume: Option<Walk>,
    /// The first sync to read again from the newest, with its next `seq`.
    first_restart: Option<i64>,
    /// A walk stopped early: the sync ends there.
    stopped: bool,
}

impl Engine {
    /// One sync (4.1): the walk that the last sync left, the newest posts,
    /// then the first sync again when X refused its place. Never an error
    /// once it began, but for the store.
    pub(super) async fn run_x_sync(&self) -> Result<pb::XSync, EngineError> {
        let Some(file) = self.x_file().await?.filter(XFile::signed_in) else {
            return Err(failed(ErrorCode::FailedPrecondition, NOT_SIGNED_IN));
        };
        let setup = self.x_setup();
        let first_sync = self.store(|s| s.x_top_seq())?.is_none();
        let mut run = Run {
            deadline: Instant::now() + setup.sync_wait,
            setup,
            references: References::default(),
            new_posts: 0,
            reads: 0,
            problem: String::new(),
            resume: None,
            first_restart: file.first_restart,
            stopped: false,
        };
        if let Some(walk) = file.resume {
            self.x_walk(&mut run, walk, false).await?;
        }
        if !run.stopped {
            let top = self.store(|s| s.x_top_seq())?;
            let walk = Walk {
                token: None,
                seq: top.unwrap_or(0) + WALK_SEQ_ROOM,
                first: top.is_none(),
            };
            self.x_walk(&mut run, walk, false).await?;
        }
        if !run.stopped
            && let Some(seq) = run.first_restart.take()
        {
            let walk = Walk {
                token: None,
                seq,
                first: true,
            };
            self.x_walk(&mut run, walk, true).await?;
        }
        let Run {
            new_posts,
            reads,
            problem,
            resume,
            first_restart,
            ..
        } = run;
        // The folders cost a read each: only after a sync that brought a post (4.4).
        let folders = (new_posts > 0 || first_sync) && problem.is_empty();
        self.x_update(|file| {
            file.last_sync_ms = now_ms() as i64;
            file.last_sync_new = new_posts;
            file.last_sync_reads = reads;
            // A sign-in during the sync keeps its tokens, and its account no problem.
            file.problem = if problem == SIGN_IN_AGAIN && file.signed_in() {
                String::new()
            } else {
                problem
            };
            file.resume = resume;
            file.first_restart = first_restart;
        })
        .await?;
        self.x_background(folders);
        Ok(pb::XSync {
            new_posts,
            reads,
            account: Some(self.x_account().await?),
        })
    }

    /// Reads on from `walk` until its end, a known post (but in the first
    /// sync), or a stop. `restart`: the first sync read again from the newest.
    async fn x_walk(&self, run: &mut Run, mut walk: Walk, restart: bool) -> Result<(), EngineError> {
        let state = self.x_state();
        let mut used: HashSet<String> = walk.token.iter().cloned().collect();
        loop {
            let max_results = if walk.first { X_FIRST_PAGE } else { 1 };
            let (setup, old_names, token) = (&run.setup, &state.old_names, walk.token.as_deref());
            let read = self
                .x_read(setup, run.deadline, |user_id, access_token| async move {
                    api::bookmarks(setup, old_names, &user_id, &access_token, max_results, token).await
                })
                .await;
            let page = match read {
                Ok(page) => page,
                Err(stop) => {
                    // A 400 refuses the read itself (its place may be too old): never tried again.
                    let refused = matches!(stop, Some(Failure::Status { status: 400, .. }));
                    run.stopped = true;
                    if let Some(failure) = stop {
                        run.problem = self.x_stop(failure).await;
                    }
                    if walk.token.is_some() && !refused {
                        run.resume = Some(walk);
                    } else if walk.first && (restart || (refused && walk.token.is_some())) {
                        // The older posts of the first sync are not lost: it reads again from the newest.
                        run.first_restart = Some(walk.seq);
                    }
                    return Ok(());
                }
            };
            let posts = items(&page["data"]);
            run.reads += posts.len() as u32;
            let mut fresh = Vec::new();
            let mut known = false;
            for post in posts {
                let Some(post_id) = post["id"].as_str().filter(|id| !id.is_empty()) else {
                    continue;
                };
                if self.store(|s| s.has_x_post(post_id))? {
                    if walk.first {
                        continue;
                    }
                    known = true;
                    break;
                }
                fresh.push((post_id, post));
            }
            let expanded = self.x_references(run, &page, &fresh).await?;
            let includes = expanded.as_ref().unwrap_or(&page["includes"]);
            for (post_id, post) in fresh {
                let row = post_row(post_id, post, includes, walk.seq, now_ms() as i64);
                if self.store(|s| s.add_x_post(&row))? {
                    walk.seq -= 1;
                    run.new_posts += 1;
                }
            }
            if known {
                return Ok(());
            }
            match api::next_place(&page, &mut used) {
                Some(token) => walk.token = Some(token),
                None => return Ok(()),
            }
            if run.stopped {
                run.resume = Some(walk);
                return Ok(());
            }
        }
    }

    /// Resolve a page together so shared ancestors cost at most one lookup.
    /// On a stop we still store the bookmarks with all the context we got.
    async fn x_references(&self, run: &mut Run, page: &Value, fresh: &[(&str, &Value)]) -> Result<Option<Value>, EngineError> {
        let mut pending: Vec<_> = fresh.iter().flat_map(|(_, post)| referred(post)).map(str::to_owned).collect();
        if pending.is_empty() {
            return Ok(None);
        }
        let refs = &mut run.references;
        refs.include(&page["includes"]);
        let mut seen = HashSet::new();
        let mut resolved = Vec::new();
        let state = self.x_state();
        let setup = &run.setup;
        while !pending.is_empty() {
            let mut batch = Vec::new();
            while let Some(id) = pending.pop() {
                if seen.contains(&id) {
                    continue;
                }
                if let Some(post) = items(&page["data"]).iter().find(|p| p["id"] == id) {
                    refs.posts.insert(id.clone(), post.clone());
                }
                if !refs.posts.contains_key(&id) && refs.requested.insert(id.clone()) {
                    self.x_saved_reference(refs, &id).await?;
                    if !refs.posts.contains_key(&id) {
                        batch.push(id);
                        if batch.len() == X_FIRST_PAGE as usize {
                            break;
                        }
                        continue;
                    }
                }
                if let Some(post) = refs.posts.get(&id) {
                    pending.extend(referred(post).map(str::to_owned));
                    seen.insert(id.clone());
                    resolved.push(id);
                }
            }
            // Another saved parent may have supplied an ID already queued for X.
            let (available, batch): (Vec<_>, Vec<_>) = batch.into_iter().partition(|id| refs.posts.contains_key(id));
            pending.extend(available);
            if batch.is_empty() {
                continue;
            }
            let old_names = &state.old_names;
            let ids = &batch;
            let read = self
                .x_read(setup, run.deadline, |_, access_token| async move {
                    api::lookup(setup, old_names, &access_token, ids).await
                })
                .await;
            match read {
                Ok(answer) => {
                    let data = items(&answer["data"]);
                    run.reads += data.len() as u32;
                    refs.include(&answer["includes"]);
                    index(&mut refs.posts, data, "id");
                    if data.len() < batch.len() {
                        tracing::warn!(requested = batch.len(), received = data.len(), "X omitted referenced posts");
                    }
                    pending.extend(batch);
                }
                Err(Some(Failure::Status {
                    status: status @ (403 | 404),
                    ..
                })) => {
                    tracing::warn!(status, "X denied access to referenced posts");
                }
                Err(stop) => {
                    run.stopped = true;
                    if let Some(failure) = stop {
                        run.problem = self.x_stop(failure).await;
                    }
                    break;
                }
            }
        }
        Ok(Some(refs.expanded(&page["includes"], fresh, &resolved)))
    }

    /// A parent may itself be an older bookmark. Reuse its saved context.
    async fn x_saved_reference(&self, refs: &mut References, id: &str) -> Result<(), EngineError> {
        let parent = id.to_owned();
        if let Some(stored) = self.store_blocking(move |engine| engine.store(|s| s.x_post(&parent))).await? {
            let saved: Value =
                serde_json::from_str(&stored.json).map_err(|error| EngineError::internal("the JSON of a saved X post", error))?;
            refs.include(&saved["includes"]);
            refs.posts.insert(id.to_owned(), saved["data"].clone());
        }
        Ok(())
    }
}

/// Only for one sync, including IDs that X could not return.
#[derive(Default)]
struct References {
    posts: HashMap<String, Value>,
    users: HashMap<String, Value>,
    media: HashMap<String, Value>,
    requested: HashSet<String>,
}

fn items(list: &Value) -> &[Value] {
    list.as_array().map(Vec::as_slice).unwrap_or_default()
}

fn index(map: &mut HashMap<String, Value>, items: &[Value], field: &str) {
    for item in items {
        if let Some(id) = item[field].as_str() {
            map.insert(id.to_owned(), item.clone());
        }
    }
}

impl References {
    fn include(&mut self, includes: &Value) {
        for post in POST_KEYS.iter().flat_map(|key| items(&includes[*key])) {
            // An ID alone is a link, so it still needs a lookup.
            if let Some(id) = post["id"].as_str()
                && post
                    .as_object()
                    .is_some_and(|fields| fields.keys().any(|key| key != "id" && key != "type"))
            {
                self.posts.insert(id.to_owned(), post.clone());
            }
        }
        index(&mut self.users, items(&includes["users"]), "id");
        index(&mut self.media, items(&includes["media"]), "media_key");
    }

    /// Keep the original page's names and prefer its author and media records.
    fn expanded(&self, includes: &Value, fresh: &[(&str, &Value)], resolved: &[String]) -> Value {
        let key = if includes["tweets"].is_array() || fresh.iter().any(|(_, p)| p["referenced_tweets"].is_array()) {
            "tweets"
        } else {
            "posts"
        };
        let posts: Vec<_> = resolved.iter().filter_map(|id| self.posts.get(id)).collect();
        let mut users = items(&includes["users"]).iter().collect::<Vec<_>>();
        let mut media = items(&includes["media"]).iter().collect::<Vec<_>>();
        let mut authors: HashSet<_> = ids(&includes["users"], "id").collect();
        let mut keys: HashSet<_> = ids(&includes["media"], "media_key").collect();
        for post in &posts {
            if let Some(id) = post["author_id"].as_str()
                && authors.insert(id)
                && let Some(user) = self.users.get(id)
            {
                users.push(user);
            }
            media.extend(
                own_media(post)
                    .into_iter()
                    .filter(|key| keys.insert(*key))
                    .filter_map(|key| self.media.get(key)),
            );
        }
        json!({(key): posts, "users": users, "media": media})
    }
}

/// The values of `field` in the items of `list`, as text.
fn ids<'a>(list: &'a Value, field: &str) -> impl Iterator<Item = &'a str> {
    items(list).iter().filter_map(move |item| item[field].as_str())
}

/// Follow only links to earlier posts, never a conversation or its replies.
fn referred(post: &Value) -> impl Iterator<Item = &str> {
    ["referenced_posts", "referenced_tweets"]
        .into_iter()
        .flat_map(|key| items(&post[key]))
        .filter(|item| matches!(item["type"].as_str(), Some("quoted" | "replied_to" | "retweeted" | "reposted")))
        .filter_map(|item| item["id"].as_str())
        .filter(|id| !id.is_empty() && id.bytes().all(|byte| byte.is_ascii_digit()))
}

/// The keys of the post's own media, in their order.
fn own_media(post: &Value) -> Vec<&str> {
    items(&post["attachments"]["media_keys"]).iter().filter_map(Value::as_str).collect()
}

/// The items of `includes[key]` whose `field` is one of `wanted`, in X's
/// order, under `key` in `kept` when there is one.
fn keep(kept: &mut Map<String, Value>, includes: &Value, key: &str, field: &str, wanted: &HashSet<&str>) {
    let items: Vec<Value> = items(&includes[key])
        .iter()
        .filter(|item| item[field].as_str().is_some_and(|id| wanted.contains(&id)))
        .cloned()
        .collect();
    if !items.is_empty() {
        kept.insert(key.to_string(), Value::Array(items));
    }
}

/// The post as one document (4.2): `{"data": <the post>, "includes": …}`
/// with only what this post refers to, by X's own key names. Above
/// `X_POST_JSON_MAX_BYTES`, `includes` keeps only the author and the
/// post's own media.
fn kept_json(post: &Value, includes: &Value) -> String {
    let author = post["author_id"].as_str().unwrap_or_default();
    let own = own_media(post);
    let by_id: HashMap<_, _> = POST_KEYS
        .iter()
        .flat_map(|key| items(&includes[*key]))
        .filter_map(|other| Some((other["id"].as_str()?, other)))
        .collect();
    let mut users = HashSet::from([author]);
    let mut media: HashSet<_> = own.iter().copied().collect();
    let mut pending = vec![post];
    let mut refs = HashSet::new();
    while let Some(next) = pending.pop() {
        for id in referred(next) {
            if post["id"] != id
                && refs.insert(id)
                && let Some(&other) = by_id.get(id)
            {
                users.extend(other["author_id"].as_str());
                media.extend(own_media(other));
                pending.push(other);
            }
        }
    }
    let mut kept = Map::new();
    keep(&mut kept, includes, "users", "id", &users);
    keep(&mut kept, includes, "media", "media_key", &media);
    for key in POST_KEYS {
        keep(&mut kept, includes, key, "id", &refs);
    }
    let whole = json!({"data": post, "includes": kept}).to_string();
    if whole.len() <= X_POST_JSON_MAX_BYTES {
        return whole;
    }
    let mut kept = Map::new();
    keep(&mut kept, includes, "users", "id", &HashSet::from([author]));
    keep(&mut kept, includes, "media", "media_key", &own.into_iter().collect());
    json!({"data": post, "includes": kept}).to_string()
}

/// The row of a new post: its JSON, its author's names, its long text
/// (`note_post` or `note_tweet`) else its text, and its own media, each
/// with the address to download (4.5).
fn post_row(post_id: &str, post: &Value, includes: &Value, seq: i64, saved_ms: i64) -> XPostRow {
    let author_id = post["author_id"].as_str().unwrap_or_default();
    let author = includes["users"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|user| user["id"].as_str() == Some(author_id))
        .unwrap_or(&Value::Null);
    let text = ["note_post", "note_tweet"]
        .into_iter()
        .find_map(|key| post[key]["text"].as_str())
        .or_else(|| post["text"].as_str())
        .unwrap_or_default();
    let media = own_media(post)
        .into_iter()
        .filter_map(|key| {
            let medium = includes["media"]
                .as_array()?
                .iter()
                .find(|medium| medium["media_key"].as_str() == Some(key))?;
            Some(media_row(post_id, key, medium))
        })
        .collect();
    XPostRow {
        post_id: post_id.to_string(),
        seq,
        json: kept_json(post, includes),
        author_username: author["username"].as_str().unwrap_or_default().to_string(),
        author_name: author["name"].as_str().unwrap_or_default().to_string(),
        text: text.to_string(),
        saved_ms,
        media,
    }
}

/// A medium to download (4.5): a photo's `url`; a video's or a GIF's
/// `video/mp4` variant with the highest `bit_rate`, and its picture.
fn media_row(post_id: &str, media_key: &str, medium: &Value) -> XMediaRow {
    let kind = medium["type"].as_str().unwrap_or_default();
    let best_mp4 = medium["variants"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|variant| variant["content_type"].as_str() == Some("video/mp4"))
        .max_by_key(|variant| variant["bit_rate"].as_i64().unwrap_or(0))
        .and_then(|variant| variant["url"].as_str());
    let (url, preview_url) = match kind {
        "photo" => (medium["url"].as_str(), None),
        _ => (best_mp4, medium["preview_image_url"].as_str()),
    };
    XMediaRow {
        post_id: post_id.to_string(),
        media_key: media_key.to_string(),
        kind: kind.to_string(),
        url: url.unwrap_or_default().to_string(),
        preview_url: preview_url.unwrap_or_default().to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn includes() -> Value {
        json!({
            "users": [
                {"id": "1", "username": "ann", "name": "Ann"},
                {"id": "2", "username": "bob", "name": "Bob"},
                {"id": "3", "username": "cy", "name": "Cy"}
            ],
            "media": [
                {"media_key": "3_10", "type": "photo", "url": "https://pbs.twimg.com/media/a.jpg"},
                {"media_key": "7_20", "type": "video", "preview_image_url": "https://pbs.twimg.com/p.jpg", "variants": [
                    {"content_type": "application/x-mpegURL", "url": "https://video.twimg.com/v.m3u8"},
                    {"content_type": "video/mp4", "bit_rate": 832000, "url": "https://video.twimg.com/low.mp4"},
                    {"content_type": "video/mp4", "bit_rate": 2176000, "url": "https://video.twimg.com/high.mp4"},
                    {"content_type": "video/mp4", "bit_rate": 256000, "url": "https://video.twimg.com/tiny.mp4"}
                ]},
                {"media_key": "3_30", "type": "photo", "url": "https://pbs.twimg.com/media/q.jpg"}
            ],
            "posts": [{"id": "900", "author_id": "3", "text": "quoted", "attachments": {"media_keys": ["3_30"]}}]
        })
    }

    #[test]
    fn e1801_a_post_keeps_only_what_it_refers_to() {
        let first = json!({"id": "100", "author_id": "1", "text": "one", "attachments": {"media_keys": ["3_10"]},
            "referenced_posts": [{"type": "quoted", "id": "900"}]});
        let kept: Value = serde_json::from_str(&kept_json(&first, &includes())).expect("JSON");
        assert_eq!(kept["data"], first);
        assert_eq!(ids(&kept["includes"]["users"], "id").collect::<Vec<_>>(), ["1", "3"]);
        assert_eq!(ids(&kept["includes"]["media"], "media_key").collect::<Vec<_>>(), ["3_10", "3_30"]);
        assert_eq!(ids(&kept["includes"]["posts"], "id").collect::<Vec<_>>(), ["900"]);

        let second = json!({"id": "101", "author_id": "2", "text": "two", "attachments": {"media_keys": ["7_20"]}});
        let kept: Value = serde_json::from_str(&kept_json(&second, &includes())).expect("JSON");
        assert_eq!(
            kept["includes"].as_object().expect("includes").keys().collect::<Vec<_>>(),
            ["media", "users"]
        );
        assert_eq!(ids(&kept["includes"]["users"], "id").collect::<Vec<_>>(), ["2"]);
    }

    #[test]
    fn e1801_the_old_names_are_read_too() {
        let mut old = includes();
        old["tweets"] = old["posts"].take();
        old.as_object_mut().expect("object").remove("posts");
        let post = json!({"id": "100", "author_id": "1", "text": "short", "note_tweet": {"text": "the long text"},
            "referenced_tweets": [{"type": "quoted", "id": "900"}]});
        let row = post_row("100", &post, &old, 5, 6);
        let kept: Value = serde_json::from_str(&row.json).expect("JSON");
        assert_eq!(ids(&kept["includes"]["tweets"], "id").collect::<Vec<_>>(), ["900"]);
        assert!(kept["includes"].get("posts").is_none());
        assert_eq!(
            (row.text.as_str(), row.author_username.as_str(), row.author_name.as_str()),
            ("the long text", "ann", "Ann")
        );
    }

    #[test]
    fn e1801_a_video_takes_its_best_mp4_and_its_picture() {
        let post = json!({"id": "101", "author_id": "2", "text": "two", "attachments": {"media_keys": ["7_20", "3_10", "3_404"]}});
        let row = post_row("101", &post, &includes(), 9, 10);
        assert_eq!(
            row.media,
            [
                XMediaRow {
                    post_id: "101".into(),
                    media_key: "7_20".into(),
                    kind: "video".into(),
                    url: "https://video.twimg.com/high.mp4".into(),
                    preview_url: "https://pbs.twimg.com/p.jpg".into(),
                },
                XMediaRow {
                    post_id: "101".into(),
                    media_key: "3_10".into(),
                    kind: "photo".into(),
                    url: "https://pbs.twimg.com/media/a.jpg".into(),
                    preview_url: String::new(),
                },
            ]
        );
    }
}
