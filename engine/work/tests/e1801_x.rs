//! Card E1801: signing in to X and the bookmarks, with their folders and
//! media (CONTRACTS-18.md sections 3 and 4, the tests of 4.7), through a
//! real engine against a fake X: a loopback HTTP server that answers as X
//! does, and a fake `curl` for the media. No call leaves this Mac.

mod common;
mod support;

use std::collections::{HashMap, VecDeque};
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use base64::Engine as _;
use bastion_core::Paths;
use bastion_core::limits::{X_MEDIA_CHUNK, X_MEDIA_MAX_BYTES, X_POST_JSON_MAX_BYTES, X_POST_LIST_BYTES};
use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_term::registry::Caller;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use support::http::{HttpServer, Reply, Request};
use support::{P4World, PATIENCE, app, cli};

/// The account of the fake X.
const USER: &str = "42";
const BOOKMARKS: &str = "/2/users/42/bookmarks";
const FOLDERS: &str = "/2/users/42/bookmarks/folders";
/// A stand-in, not the form of a real Client ID.
const CLIENT_ID: &str = "test-client-id";
const CALLBACK: &str = "http://127.0.0.1:47615/x/callback";

// ------------------------------------------------------------ the fake X

/// Holds the reads of the bookmarks from the `from`-th on (0 is the first)
/// until the test opens it. It never gives up on its own.
#[derive(Default)]
struct Hold {
    from: usize,
    began: AtomicBool,
    open: Mutex<bool>,
    wake: Condvar,
}

impl Hold {
    fn wait(&self) {
        self.began.store(true, Ordering::SeqCst);
        let mut open = self.open.lock().expect("lock");
        while !*open {
            open = self.wake.wait(open).expect("wait");
        }
    }

    fn open(&self) {
        *self.open.lock().expect("lock") = true;
        self.wake.notify_all();
    }
}

/// Opens a hold when the test ends, whatever happened.
struct OpenAtEnd(Arc<Hold>);

impl Drop for OpenAtEnd {
    fn drop(&mut self) {
        self.0.open();
    }
}

/// What the fake X holds, and the answers a test scripts.
struct Fake {
    /// Newest first, by the new names.
    bookmarks: Vec<Value>,
    users: Vec<Value>,
    media: Vec<Value>,
    /// The posts that bookmarks refer to.
    others: Vec<Value>,
    /// `(folder_id, name, post IDs newest first)`.
    folders: Vec<(String, String, Vec<String>)>,
    /// Answers of the token address, before its usual answer.
    token_replies: VecDeque<Reply>,
    /// One entry for each read of the bookmarks: `Some` answers in its place.
    bookmark_replies: VecDeque<Option<Reply>>,
    /// Answers of the reads of the folder list, before its usual answer.
    folder_list_replies: VecDeque<Reply>,
    /// X knows only the old names (4.3).
    old_only: bool,
    /// The token that the API takes now.
    access: String,
    tokens_given: u32,
    expires_in: i64,
    bookmark_reads: usize,
    hold: Option<Arc<Hold>>,
}

impl Default for Fake {
    fn default() -> Fake {
        Fake {
            bookmarks: Vec::new(),
            users: vec![
                json!({"id": "1", "username": "ann", "name": "Ann Example", "verified": true,
                    "profile_image_url": "https://pbs.twimg.com/profile_images/1/ann_normal.jpg"}),
                json!({"id": "2", "username": "bob", "name": "Bob", "verified": false}),
                json!({"id": "3", "username": "cy", "name": "Cy", "verified": false}),
            ],
            media: Vec::new(),
            others: Vec::new(),
            folders: Vec::new(),
            token_replies: VecDeque::new(),
            bookmark_replies: VecDeque::new(),
            folder_list_replies: VecDeque::new(),
            old_only: false,
            access: String::new(),
            tokens_given: 0,
            expires_in: 7_200,
            bookmark_reads: 0,
            hold: None,
        }
    }
}

/// The value of `name` in the query of `target`.
fn query(target: &str, name: &str) -> Option<String> {
    target.split_once('?')?.1.split('&').find_map(|pair| {
        let (key, value) = pair.split_once('=')?;
        (key == name).then(|| decode(value))
    })
}

/// A URL query value with its `%XX` and `+` read back.
fn decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::new();
    let mut at = 0;
    while at < bytes.len() {
        match bytes[at] {
            b'%' if at + 3 <= bytes.len() => {
                out.push(u8::from_str_radix(&text[at + 1..at + 3], 16).expect("a %XX"));
                at += 3;
            }
            b'+' => {
                out.push(b' ');
                at += 1;
            }
            byte => {
                out.push(byte);
                at += 1;
            }
        }
    }
    String::from_utf8(out).expect("UTF-8")
}

/// The members of a form body.
fn form(body: &str) -> HashMap<String, String> {
    body.split('&')
        .filter_map(|pair| pair.split_once('='))
        .map(|(name, value)| (name.to_string(), decode(value)))
        .collect()
}

/// One page of `list` from `pagination_token` (`p<offset>`), `max_results` long.
fn page_of<T: Clone>(list: &[T], target: &str) -> (Vec<T>, Option<String>) {
    let start: usize = query(target, "pagination_token")
        .map(|token| token.trim_start_matches('p').parse().expect("a token of the fake"))
        .unwrap_or(0);
    let max: usize = query(target, "max_results").expect("max_results").parse().expect("a number");
    let end = (start + max).min(list.len());
    let next = (end < list.len()).then(|| format!("p{end}"));
    (list[start.min(end)..end].to_vec(), next)
}

fn answer(fake: &Mutex<Fake>, request: &Request) -> Reply {
    let path = request.path().to_string();
    if request.method == "POST" && path == "/2/oauth2/token" {
        let mut fake = fake.lock().expect("lock");
        if let Some(reply) = fake.token_replies.pop_front() {
            return reply;
        }
        fake.tokens_given += 1;
        let n = fake.tokens_given;
        fake.access = format!("access-{n}");
        return Reply::json(&json!({
            "token_type": "bearer", "expires_in": fake.expires_in, "access_token": fake.access,
            "scope": "tweet.read users.read bookmark.read offline.access", "refresh_token": format!("refresh-{n}")
        }));
    }
    // A read of the bookmarks takes its scripted answer when it comes, before a hold.
    let mut scripted = None;
    if path == BOOKMARKS {
        let (read, hold) = {
            let mut fake = fake.lock().expect("lock");
            fake.bookmark_reads += 1;
            scripted = fake.bookmark_replies.pop_front().flatten();
            (fake.bookmark_reads - 1, fake.hold.clone())
        };
        if let Some(hold) = hold.filter(|hold| read >= hold.from) {
            hold.wait();
        }
    }
    let mut fake = fake.lock().expect("lock");
    if request.header("authorization") != Some(format!("Bearer {}", fake.access).as_str()) {
        return Reply::json_status(
            401,
            &json!({"title": "Unauthorized", "type": "about:blank", "status": 401, "detail": "Unauthorized"}),
        );
    }
    match path.as_str() {
        "/2/users/me" => Reply::json(&json!({"data": {"id": USER, "username": "owner", "name": "The Owner",
            "profile_image_url": "https://pbs.twimg.com/profile_images/9/owner_normal.jpg", "verified": true}})),
        BOOKMARKS => {
            if let Some(reply) = scripted {
                return reply;
            }
            let old = query(&request.target, "tweet.fields").is_some();
            if fake.old_only && !old {
                return Reply::json_status(
                    400,
                    &json!({
                    "errors": [{"parameters": {"post.fields": ["note_post"]},
                        "message": "The `post.fields` query parameter value [note_post] is not one of [article,attachments,author_id]"}],
                    "title": "Invalid Request", "detail": "One or more parameters to your request was invalid.",
                    "type": "https://api.twitter.com/2/problems/invalid-request"}),
                );
            }
            let (data, next) = page_of(&fake.bookmarks, &request.target);
            let mut includes = json!({"users": fake.users, "media": fake.media});
            if !fake.others.is_empty() {
                includes["posts"] = json!(fake.others);
            }
            let mut page = json!({"data": data, "includes": includes, "meta": {"result_count": data.len()}});
            if let Some(next) = next {
                page["meta"]["next_token"] = json!(next);
            }
            let mut text = page.to_string();
            if old {
                text = text
                    .replace("note_post", "note_tweet")
                    .replace("referenced_posts", "referenced_tweets")
                    .replace("\"posts\":", "\"tweets\":");
            }
            Reply::status(200)
                .header("Content-Type", "application/json")
                .body(text.into_bytes())
        }
        FOLDERS => {
            if let Some(reply) = fake.folder_list_replies.pop_front() {
                return reply;
            }
            let folders: Vec<Value> = fake.folders.iter().map(|(id, name, _)| json!({"id": id, "name": name})).collect();
            Reply::json(&json!({"data": folders, "meta": {"result_count": folders.len()}}))
        }
        _ => match path.strip_prefix(&format!("{FOLDERS}/")) {
            Some(folder_id) => {
                let Some((_, _, posts)) = fake.folders.iter().find(|(id, _, _)| id == folder_id) else {
                    return Reply::json_status(404, &json!({"title": "Not Found"}));
                };
                let (ids, next) = page_of(posts, &request.target);
                let data: Vec<Value> = ids.iter().map(|id| json!({"id": id})).collect();
                let mut page = json!({"data": data, "meta": {"result_count": data.len()}});
                if let Some(next) = next {
                    page["meta"]["next_token"] = json!(next);
                }
                Reply::json(&page)
            }
            None => Reply::json_status(404, &json!({"title": "Not Found"})),
        },
    }
}

/// The fake `curl`: it logs its arguments, a line `--` after them, and
/// writes the file that `-o` names. A `huge` address is above
/// `--max-filesize`, a `broken` one fails, an `.mp4` is 2,000,000 bytes.
const FAKE_CURL: &str = r#"#!/bin/sh
out=''; url=''; prev=''
for arg in "$@"; do
  [ "$prev" = "-o" ] && out="$arg"
  prev="$arg"; url="$arg"
done
# The engine runs curl with no environment: only builtins and full paths here.
log="${0%/*}/curl.log"
for arg in "$@"; do printf '%s\n' "$arg" >> "$log"; done
printf '%s\n' '--' >> "$log"
case "$url" in
  *huge*) exit 63 ;;
  *broken*) printf 'curl: (22) The requested URL returned error: 404\n' >&2; exit 22 ;;
  *.mp4*) /bin/dd if=/dev/zero of="$out" bs=1000 count=2000 2>/dev/null ;;
  *) printf 'image of %s' "$url" > "$out" ;;
esac
"#;

/// A bookmark by the new names.
fn bookmark(id: &str) -> Value {
    json!({"id": id, "author_id": "1", "text": format!("post {id}"), "created_at": "2026-11-25T10:00:00.000Z",
        "public_metrics": {"like_count": 3}})
}

// ------------------------------------------------------------ the world

struct XWorld {
    w: P4World,
    x: HttpServer,
    fake: Arc<Mutex<Fake>>,
    /// The Mac app: a token device of the host, an approver.
    mac: Caller,
}

impl XWorld {
    /// An engine with the Client ID set, that reaches the fake X.
    async fn new() -> XWorld {
        let w = P4World::new().await;
        let fake = Arc::new(Mutex::new(Fake::default()));
        let seen = fake.clone();
        let x = HttpServer::start(move |request| answer(&seen, request)).await;
        let curl = w.top.join("curl");
        std::fs::write(&curl, FAKE_CURL).expect("the fake curl");
        std::fs::set_permissions(&curl, std::fs::Permissions::from_mode(0o755)).expect("its mode");
        let mac_id = new_id();
        DeviceStore::open(&w.paths().devices_file())
            .expect("the devices file")
            .issue(&mac_id, "MacBook")
            .expect("a token device");
        let world = XWorld {
            w,
            x,
            fake,
            mac: Caller {
                device_id: mac_id,
                local: false,
                connection: support::connection(),
                peer_pid: None,
            },
        };
        world.setup(Duration::from_secs(600), Duration::from_secs(60));
        world.client_id(Some(CLIENT_ID));
        world
    }

    fn setup(&self, login_wait: Duration, sync_wait: Duration) {
        self.w
            .engine
            .set_x_setup(&self.x.origin(), "https://x.test", &self.w.top.join("curl"), login_wait, sync_wait);
    }

    fn fake(&self) -> std::sync::MutexGuard<'_, Fake> {
        self.fake.lock().expect("lock")
    }

    /// The Client ID in the Vault's file, as the Vault (E1803) writes it.
    fn client_id(&self, value: Option<&str>) {
        let keys: Vec<Value> = value
            .iter()
            .map(|value| json!({"key_id": "x_client_id", "name": "X", "value": value, "set_ms": 1}))
            .collect();
        std::fs::write(self.state().join("vault.json"), json!({"keys": keys}).to_string()).expect("vault.json");
    }

    fn state(&self) -> PathBuf {
        self.w.paths().state()
    }

    fn x_file(&self) -> Value {
        serde_json::from_slice(&std::fs::read(self.state().join("x.json")).expect("x.json")).expect("JSON")
    }

    async fn exec(&self, caller: &Caller, body: Body) -> Result<Outcome, pb::Error> {
        self.w.exec(caller, body).await
    }

    async fn begin(&self) -> pb::XLogin {
        match self
            .exec(&self.mac, Body::BeginXLogin(pb::BeginXLogin { redirect_port: 47_615 }))
            .await
        {
            Ok(Outcome::XLogin(login)) => login,
            other => panic!("x_login: {other:?}"),
        }
    }

    async fn finish(&self, code: &str, state: &str) -> Result<pb::XAccount, pb::Error> {
        let finish = Body::FinishXLogin(pb::FinishXLogin {
            code: code.into(),
            state: state.into(),
        });
        self.exec(&self.mac, finish).await.map(|outcome| match outcome {
            Outcome::XAccount(account) => account,
            other => panic!("x_account: {other:?}"),
        })
    }

    async fn sign_in(&self) -> pb::XAccount {
        let login = self.begin().await;
        let state = query(&login.authorize_url, "state").expect("state");
        self.finish("test-code", &state).await.expect("signed in")
    }

    async fn account(&self) -> pb::XAccount {
        match self.exec(&app(), Body::ReadXAccount(pb::ReadXAccount {})).await {
            Ok(Outcome::XAccount(account)) => account,
            other => panic!("x_account: {other:?}"),
        }
    }

    async fn sync(&self) -> pb::XSync {
        match self.exec(&app(), Body::SyncX(pb::SyncX {})).await {
            Ok(Outcome::XSync(sync)) => sync,
            other => panic!("x_sync: {other:?}"),
        }
    }

    async fn list(&self, before_seq: i64, folder_id: &str) -> pb::XPosts {
        let list = Body::ListXPosts(pb::ListXPosts {
            before_seq,
            folder_id: folder_id.into(),
            ..Default::default()
        });
        match self.exec(&app(), list).await {
            Ok(Outcome::XPosts(posts)) => posts,
            other => panic!("x_posts: {other:?}"),
        }
    }

    async fn ids(&self) -> Vec<String> {
        self.list(0, "").await.posts.into_iter().map(|post| post.post_id).collect()
    }

    async fn media(&self, media_key: &str, offset: u64, preview: bool) -> Result<pb::XMediaChunk, pb::Error> {
        let read = Body::ReadXMedia(pb::ReadXMedia {
            media_key: media_key.into(),
            offset,
            preview,
        });
        self.exec(&app(), read).await.map(|outcome| match outcome {
            Outcome::XMediaChunk(chunk) => chunk,
            other => panic!("x_media_chunk: {other:?}"),
        })
    }

    fn requests(&self, path: &str) -> Vec<Request> {
        self.x.requests().into_iter().filter(|request| request.path() == path).collect()
    }

    /// Each run of the fake `curl`: its arguments.
    fn curl_runs(&self) -> Vec<Vec<String>> {
        let log = std::fs::read_to_string(self.w.top.join("curl.log")).unwrap_or_default();
        log.split("--\n")
            .filter(|run| !run.is_empty())
            .map(|run| run.lines().map(str::to_string).collect())
            .collect()
    }

    /// Waits until `look` gives a value.
    async fn until<T>(&self, what: &str, mut look: impl AsyncFnMut() -> Option<T>) -> T {
        let start = Instant::now();
        loop {
            if let Some(found) = look().await {
                return found;
            }
            assert!(start.elapsed() < PATIENCE, "waited too long for {what}");
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
    }

    /// Waits until no medium waits.
    async fn media_done(&self) -> pb::XPosts {
        self.until("the media", async || {
            let list = self.list(0, "").await;
            let waiting = list.posts.iter().flat_map(|post| &post.media).any(|m| m.state == "waiting");
            (!waiting).then_some(list)
        })
        .await
    }
}

fn refused(outcome: Result<impl std::fmt::Debug, pb::Error>) -> (ErrorCode, String) {
    let error = outcome.expect_err("refused");
    (ErrorCode::try_from(error.code).expect("a code"), error.message)
}

/// The local time of `reset` (seconds since 1970) on this Mac, as `HH:MM`.
fn local_hh_mm(reset: i64) -> String {
    let zone = std::fs::read("/etc/localtime").ok();
    let offset = zone
        .as_deref()
        .and_then(|zone| bastion_agent::claude::usage_text::utc_offset_seconds(zone, reset * 1_000))
        .unwrap_or(0);
    let in_day = (reset + i64::from(offset)).rem_euclid(86_400);
    format!("{:02}:{:02}", in_day / 3_600, in_day / 60 % 60)
}

fn ids_of(range: std::ops::Range<usize>) -> Vec<String> {
    range.map(|n| (10_000 + n).to_string()).collect()
}

// ------------------------------------------------------------ signing in

#[tokio::test(flavor = "multi_thread")]
async fn e1801_begin_gives_the_authorize_address_with_every_parameter() {
    let t = XWorld::new().await;
    let login = t.begin().await;
    assert_eq!(login.redirect_uri, CALLBACK);
    let state = query(&login.authorize_url, "state").expect("state");
    let challenge = query(&login.authorize_url, "code_challenge").expect("code_challenge");
    for random in [&state, &challenge] {
        assert_eq!(random.len(), 43, "{random}");
        assert!(
            random.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'),
            "{random}"
        );
    }
    assert_eq!(
        login.authorize_url,
        format!(
            "https://x.test/i/oauth2/authorize?response_type=code&client_id={CLIENT_ID}\
             &redirect_uri=http%3A%2F%2F127.0.0.1%3A47615%2Fx%2Fcallback\
             &scope=tweet.read%20users.read%20bookmark.read%20offline.access\
             &state={state}&code_challenge={challenge}&code_challenge_method=S256"
        )
    );
    // Each begin is new.
    let again = t.begin().await;
    assert_ne!(query(&again.authorize_url, "state"), Some(state));
    assert_ne!(query(&again.authorize_url, "code_challenge"), Some(challenge));
    // No call to X before the finish.
    assert!(t.x.requests().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_begin_needs_the_client_id_and_the_port() {
    let t = XWorld::new().await;
    let wrong_port = t.exec(&t.mac, Body::BeginXLogin(pb::BeginXLogin { redirect_port: 8_080 })).await;
    assert_eq!(refused(wrong_port).0, ErrorCode::InvalidArgument);
    t.client_id(None);
    let begin = t.exec(&t.mac, Body::BeginXLogin(pb::BeginXLogin { redirect_port: 47_615 })).await;
    assert_eq!(
        refused(begin),
        (
            ErrorCode::FailedPrecondition,
            "Paste the Client ID of your X app in the Vault first.".to_string()
        )
    );
    assert!(!t.account().await.client_id_set);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_finish_exchanges_the_code_and_stores_the_account_with_mode_0600() {
    let t = XWorld::new().await;
    let login = t.begin().await;
    let state = query(&login.authorize_url, "state").expect("state");
    let challenge = query(&login.authorize_url, "code_challenge").expect("code_challenge");
    let before = bastion_now_ms();
    let account = t.finish("test-code-1", &state).await.expect("signed in");

    let token = &t.requests("/2/oauth2/token")[0];
    assert_eq!(token.method, "POST");
    assert_eq!(token.header("content-type"), Some("application/x-www-form-urlencoded"));
    assert_eq!(token.header("authorization"), None, "a public client sends no secret");
    let body = form(&token.text());
    let verifier = body["code_verifier"].clone();
    assert!((43..=128).contains(&verifier.len()));
    assert_eq!(
        base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes())),
        challenge
    );
    let expected: HashMap<String, String> = [
        ("code", "test-code-1"),
        ("grant_type", "authorization_code"),
        ("client_id", CLIENT_ID),
        ("redirect_uri", CALLBACK),
        ("code_verifier", verifier.as_str()),
    ]
    .into_iter()
    .map(|(name, value)| (name.to_string(), value.to_string()))
    .collect();
    assert_eq!(body, expected);

    let me = &t.requests("/2/users/me")[0];
    assert_eq!(me.header("authorization"), Some("Bearer access-1"));
    assert_eq!(
        query(&me.target, "user.fields").as_deref(),
        Some("name,username,profile_image_url,verified,verified_type")
    );

    assert_eq!(
        account,
        pb::XAccount {
            client_id_set: true,
            signed_in: true,
            user_id: USER.into(),
            username: "owner".into(),
            name: "The Owner".into(),
            profile_image_url: "https://pbs.twimg.com/profile_images/9/owner_normal.jpg".into(),
            verified: true,
            ..Default::default()
        }
    );
    assert_eq!(t.account().await, account);
    let path = t.state().join("x.json");
    assert_eq!(std::fs::metadata(&path).expect("x.json").permissions().mode() & 0o777, 0o600);
    let file = t.x_file();
    assert_eq!(
        (file["access_token"].as_str(), file["refresh_token"].as_str()),
        (Some("access-1"), Some("refresh-1"))
    );
    let expires_ms = file["expires_ms"].as_i64().expect("expires_ms");
    assert!(
        (before + 7_200_000..=bastion_now_ms() + 7_200_000).contains(&expires_ms),
        "{expires_ms}"
    );
    // Nothing else is left in the state folder by the write.
    let new_files = std::fs::read_dir(t.state())
        .expect("state")
        .filter_map(|entry| entry.ok())
        .filter(|entry| entry.file_name().to_string_lossy().ends_with(".new"))
        .count();
    assert_eq!(new_files, 0);

    // The pending sign-in was used.
    assert_eq!(
        refused(t.finish("test-code-1", &state).await),
        (ErrorCode::FailedPrecondition, "This sign-in is too old. Sign in again.".to_string())
    );
}

fn bastion_now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("the clock")
        .as_millis() as i64
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_wrong_state_or_an_old_sign_in_is_refused_and_forgotten() {
    let t = XWorld::new().await;
    let too_old = (ErrorCode::FailedPrecondition, "This sign-in is too old. Sign in again.".to_string());
    let login = t.begin().await;
    let state = query(&login.authorize_url, "state").expect("state");
    assert_eq!(refused(t.finish("test-code", "not-the-state").await), too_old);
    // The wrong one used the pending sign-in: the right state comes too late.
    assert_eq!(refused(t.finish("test-code", &state).await), too_old);

    t.setup(Duration::from_millis(200), Duration::from_secs(60));
    let login = t.begin().await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    let state = query(&login.authorize_url, "state").expect("state");
    assert_eq!(refused(t.finish("test-code", &state).await), too_old);
    assert!(t.x.requests().is_empty(), "X is not called");
    assert!(!t.state().join("x.json").exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_x_refusing_or_out_of_reach_stores_nothing() {
    let t = XWorld::new().await;
    t.fake().token_replies.push_back(Reply::json_status(
        400,
        &json!({"error": "invalid_request", "error_description": "Value passed for the authorization code was invalid."}),
    ));
    let login = t.begin().await;
    let state = query(&login.authorize_url, "state").expect("state");
    assert_eq!(
        refused(t.finish("test-code", &state).await),
        (
            ErrorCode::ToolFailed,
            "X said: Value passed for the authorization code was invalid.".to_string()
        )
    );
    assert!(!t.state().join("x.json").exists());
    assert!(!t.account().await.signed_in);

    // No X at all: a port where nothing listens.
    t.w.engine.set_x_setup(
        "http://127.0.0.1:1",
        "https://x.test",
        &t.w.top.join("curl"),
        Duration::from_secs(600),
        Duration::from_secs(60),
    );
    let login = t.begin().await;
    let state = query(&login.authorize_url, "state").expect("state");
    assert_eq!(
        refused(t.finish("test-code", &state).await),
        (ErrorCode::ToolFailed, "X could not be reached.".to_string())
    );
    assert!(!t.state().join("x.json").exists());
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_token_near_its_end_is_refreshed_and_the_rotated_refresh_token_stored() {
    let t = XWorld::new().await;
    t.fake().expires_in = 30;
    t.sign_in().await;
    t.fake().expires_in = 7_200;
    t.fake().bookmarks = vec![bookmark("500")];
    let sync = t.sync().await;
    assert_eq!(
        (sync.new_posts, sync.reads, sync.account.expect("account").problem.as_str()),
        (1, 1, "")
    );

    let tokens = t.requests("/2/oauth2/token");
    assert_eq!(tokens.len(), 2);
    let expected: HashMap<String, String> = [
        ("grant_type", "refresh_token"),
        ("refresh_token", "refresh-1"),
        ("client_id", CLIENT_ID),
    ]
    .into_iter()
    .map(|(name, value)| (name.to_string(), value.to_string()))
    .collect();
    assert_eq!(form(&tokens[1].text()), expected);
    assert_eq!(t.requests(BOOKMARKS)[0].header("authorization"), Some("Bearer access-2"));
    let file = t.x_file();
    assert_eq!(
        (file["access_token"].as_str(), file["refresh_token"].as_str()),
        (Some("access-2"), Some("refresh-2"))
    );

    // A token far from its end is not refreshed.
    t.sync().await;
    assert_eq!(t.requests("/2/oauth2/token").len(), 2);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_invalid_grant_signs_out_with_sign_in_again() {
    let t = XWorld::new().await;
    t.fake().expires_in = 30;
    t.sign_in().await;
    t.fake().token_replies.push_back(Reply::json_status(
        400,
        &json!({"error": "invalid_grant", "error_description": "Value passed for the token was invalid."}),
    ));
    let sync = t.sync().await;
    let account = sync.account.expect("account");
    assert_eq!((sync.new_posts, sync.reads), (0, 0));
    assert_eq!((account.signed_in, account.problem.as_str()), (false, "Sign in to X again."));
    assert_eq!(account.username, "owner", "the account stays, its tokens go");
    assert!(t.requests(BOOKMARKS).is_empty());
    let file = t.x_file();
    assert_eq!(
        (file["access_token"].as_str(), file["refresh_token"].as_str()),
        (Some(""), Some(""))
    );
    assert_eq!(
        refused(t.exec(&app(), Body::SyncX(pb::SyncX {})).await),
        (ErrorCode::FailedPrecondition, "Sign in to X in Settings → Vault.".to_string())
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_401_signs_out_and_a_new_sign_in_keeps_the_last_sync() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = vec![bookmark("500"), bookmark("499")];
    t.sync().await;
    t.fake().bookmarks.insert(0, bookmark("501"));
    t.fake().bookmark_replies.push_back(Some(Reply::json_status(
        401,
        &json!({"title": "Unauthorized", "type": "about:blank", "status": 401, "detail": "Unauthorized"}),
    )));
    let sync = t.sync().await;
    let account = sync.account.expect("account");
    assert_eq!((account.signed_in, account.problem.as_str()), (false, "Sign in to X again."));
    assert_eq!(account.post_count, 2, "the posts stay");

    let account = t.sign_in().await;
    assert_eq!((account.signed_in, account.problem.as_str()), (true, ""));
    assert_eq!((account.last_sync_new, account.last_sync_reads), (0, 0));
    assert!(account.last_sync_ms > 0);
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (1, 2));
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_sign_out_removes_the_token_and_keeps_the_posts() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = vec![bookmark("500")];
    t.sync().await;
    let signed_out = pb::XAccount {
        client_id_set: true,
        post_count: 1,
        ..Default::default()
    };
    for _ in 0..2 {
        match t.exec(&t.mac, Body::SignOutX(pb::SignOutX {})).await {
            Ok(Outcome::XAccount(account)) => assert_eq!(account, signed_out),
            other => panic!("x_account: {other:?}"),
        }
        assert!(!t.state().join("x.json").exists());
    }
    assert_eq!(t.ids().await, ["500"]);
    assert_eq!(t.requests("/2/oauth2/revoke").len(), 0, "X is not told");
}

// ------------------------------------------------------------ the sync

#[tokio::test(flavor = "multi_thread")]
async fn e1801_the_first_sync_reads_pages_of_100_and_a_later_one_a_post_at_a_time() {
    let t = XWorld::new().await;
    assert_eq!(
        refused(t.exec(&app(), Body::SyncX(pb::SyncX {})).await),
        (ErrorCode::FailedPrecondition, "Sign in to X in Settings → Vault.".to_string())
    );
    t.sign_in().await;
    let all = ids_of(0..250);
    t.fake().bookmarks = all.iter().map(|id| bookmark(id)).collect();
    let before = bastion_now_ms();
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (250, 250));
    let account = sync.account.expect("account");
    assert_eq!(
        (account.last_sync_new, account.last_sync_reads, account.post_count),
        (250, 250, 250)
    );
    assert!(account.last_sync_ms >= before);
    let reads = t.requests(BOOKMARKS);
    let pages: Vec<(Option<String>, Option<String>)> = reads
        .iter()
        .map(|read| (query(&read.target, "max_results"), query(&read.target, "pagination_token")))
        .collect();
    assert_eq!(
        pages,
        [
            (Some("100".into()), None),
            (Some("100".into()), Some("p100".into())),
            (Some("100".into()), Some("p200".into()))
        ]
    );
    assert!(reads.iter().all(|read| read.header("authorization") == Some("Bearer access-1")));
    // The fields of 4.3, by the new names.
    assert_eq!(
        query(&reads[0].target, "post.fields").as_deref(),
        Some(
            "article,attachments,card_uri,conversation_id,created_at,display_text_range,edit_controls,entities,lang,note_post,possibly_sensitive,public_metrics,reply_settings,source"
        )
    );
    assert_eq!(
        query(&reads[0].target, "expansions").as_deref(),
        Some("author_id,attachments.media_keys,referenced_posts")
    );
    assert_eq!(
        query(&reads[0].target, "user.fields").as_deref(),
        Some("name,username,profile_image_url,verified,verified_type,protected")
    );
    assert_eq!(
        query(&reads[0].target, "media.fields").as_deref(),
        Some("media_key,type,url,preview_image_url,width,height,duration_ms,alt_text,variants,public_metrics")
    );
    // X's order: the newest bookmark has the highest `seq`.
    assert_eq!(t.ids().await, all);

    // Three new bookmarks: four reads of one, the last one known.
    let new = ["new-1", "new-2", "new-3"].map(String::from);
    for id in new.iter().rev() {
        t.fake().bookmarks.insert(0, bookmark(id));
    }
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (3, 4));
    let reads = t.requests(BOOKMARKS);
    let later: Vec<(Option<String>, Option<String>)> = reads[3..]
        .iter()
        .map(|read| (query(&read.target, "max_results"), query(&read.target, "pagination_token")))
        .collect();
    assert_eq!(
        later,
        [
            (Some("1".into()), None),
            (Some("1".into()), Some("p1".into())),
            (Some("1".into()), Some("p2".into())),
            (Some("1".into()), Some("p3".into()))
        ]
    );
    let mut expected = new.to_vec();
    expected.extend(all.iter().cloned());
    assert_eq!(t.ids().await, expected);
    let seqs: Vec<i64> = t.list(0, "").await.posts.iter().map(|post| post.seq).collect();
    assert!(seqs.windows(2).all(|pair| pair[0] > pair[1]), "unique and falling");

    // Nothing new: one read.
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 1));
    assert_eq!(t.requests(BOOKMARKS).len(), 8);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_429_keeps_what_was_read_and_the_next_sync_goes_on() {
    let t = XWorld::new().await;
    t.sign_in().await;
    let all = ids_of(0..250);
    t.fake().bookmarks = all.iter().map(|id| bookmark(id)).collect();
    let reset = bastion_now_ms() / 1_000 + 900;
    let wait = Reply::json_status(
        429,
        &json!({"title": "Too Many Requests", "detail": "Too Many Requests", "status": 429}),
    )
    .header("x-rate-limit-reset", &reset.to_string());
    t.fake().bookmark_replies.extend([None, Some(wait.clone())]);
    let sync = t.sync().await;
    let problem = format!("X asks to wait until {}.", local_hh_mm(reset));
    assert_eq!((sync.new_posts, sync.reads), (100, 100));
    assert_eq!(sync.account.expect("account").problem, problem);
    assert_eq!(t.account().await.problem, problem);
    assert_eq!(t.ids().await, all[..100]);

    // The next sync reads the rest of the first one, then the newest.
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (150, 151));
    assert_eq!(sync.account.expect("account").problem, "");
    let tokens: Vec<(Option<String>, Option<String>)> = t.requests(BOOKMARKS)[2..]
        .iter()
        .map(|read| (query(&read.target, "max_results"), query(&read.target, "pagination_token")))
        .collect();
    assert_eq!(
        tokens,
        [
            (Some("100".into()), Some("p100".into())),
            (Some("100".into()), Some("p200".into())),
            (Some("1".into()), None)
        ]
    );
    assert_eq!(t.ids().await, all);

    // A later sync stopped after one of three new posts goes on at the next.
    for id in ["new-3", "new-2", "new-1"] {
        t.fake().bookmarks.insert(0, bookmark(id));
    }
    t.fake().bookmark_replies.extend([None, Some(wait)]);
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (1, 1));
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (2, 4));
    let mut expected: Vec<String> = ["new-1", "new-2", "new-3"].map(String::from).to_vec();
    expected.extend(all);
    assert_eq!(t.ids().await, expected);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_sync_stops_at_its_wait_and_on_an_x_out_of_reach() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = vec![bookmark("500")];
    t.sync().await;
    for id in ["503", "502", "501"] {
        t.fake().bookmarks.insert(0, bookmark(id));
    }
    // The second read never answers within the wait of the sync.
    let hold = Arc::new(Hold {
        from: 2,
        ..Hold::default()
    });
    let _open = OpenAtEnd(hold.clone());
    t.fake().hold = Some(hold.clone());
    t.setup(Duration::from_secs(600), Duration::from_secs(2));
    let sync = t.sync().await;
    assert!(hold.began.load(Ordering::SeqCst));
    assert_eq!((sync.new_posts, sync.reads), (1, 1));
    assert_eq!(sync.account.expect("account").problem, "");
    hold.open();

    // A 5xx: X could not be reached, and the next sync goes on.
    t.setup(Duration::from_secs(600), Duration::from_secs(60));
    t.fake()
        .bookmark_replies
        .push_back(Some(Reply::json_status(503, &json!({"title": "Service Unavailable"}))));
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 0));
    assert_eq!(sync.account.expect("account").problem, "X could not be reached.");
    // The walk that stopped reads 502, 503 and the known 500; the newest, 501, is known.
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (2, 4));
    assert_eq!(t.ids().await, ["501", "502", "503", "500"]);

    // A kept walk that X refuses with a 400 is dropped: the next sync starts at the newest.
    for id in ["506", "505", "504"] {
        t.fake().bookmarks.insert(0, bookmark(id));
    }
    let wait = Reply::json_status(429, &json!({"title": "Too Many Requests"}));
    t.fake().bookmark_replies.extend([None, Some(wait)]);
    assert_eq!(t.sync().await.new_posts, 1);
    t.fake().bookmark_replies.push_back(Some(Reply::json_status(
        400,
        &json!({"errors": [{"parameters": {"pagination_token": ["p1"]}, "message": "The `pagination_token` query parameter value [p1] is not valid"}],
            "title": "Invalid Request", "detail": "One or more parameters to your request was invalid."}),
    )));
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 0));
    assert_eq!(
        sync.account.expect("account").problem,
        "X said: One or more parameters to your request was invalid."
    );
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 1));
    let reads = t.requests(BOOKMARKS);
    assert_eq!(query(&reads[reads.len() - 1].target, "pagination_token"), None);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_two_syncs_at_once_make_one_sync() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = ids_of(0..5).iter().map(|id| bookmark(id)).collect();
    let hold = Arc::new(Hold::default());
    let _open = OpenAtEnd(hold.clone());
    t.fake().hold = Some(hold.clone());
    let (first, second) = tokio::join!(t.sync(), async {
        t.until("the first read", async || hold.began.load(Ordering::SeqCst).then_some(()))
            .await;
        // The second comes while the first waits for X.
        let second = t.sync();
        tokio::pin!(second);
        tokio::select! {
            _ = &mut second => panic!("the second sync answered before the first"),
            _ = tokio::time::sleep(Duration::from_millis(500)) => {}
        }
        hold.open();
        second.await
    });
    assert_eq!((first.new_posts, first.reads), (5, 5));
    assert_eq!(first, second);
    assert_eq!(t.requests(BOOKMARKS).len(), 1);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_400_naming_post_fields_turns_to_the_old_names_until_a_restart() {
    let mut t = XWorld::new().await;
    t.sign_in().await;
    t.fake().old_only = true;
    t.fake().bookmarks = vec![json!({"id": "500", "author_id": "1", "text": "short", "note_post": {"text": "the long text"}})];
    let sync = t.sync().await;
    assert_eq!(
        (sync.new_posts, sync.reads, sync.account.expect("account").problem.as_str()),
        (1, 1, "")
    );
    let reads = t.requests(BOOKMARKS);
    assert_eq!(reads.len(), 2);
    assert!(query(&reads[0].target, "post.fields").is_some());
    assert_eq!(
        query(&reads[1].target, "tweet.fields").as_deref(),
        Some(
            "article,attachments,author_id,card_uri,conversation_id,created_at,display_text_range,edit_controls,entities,lang,note_tweet,possibly_sensitive,public_metrics,referenced_tweets,reply_settings,source"
        )
    );
    assert_eq!(
        query(&reads[1].target, "expansions").as_deref(),
        Some("author_id,attachments.media_keys,referenced_tweets.id,referenced_tweets.id.author_id")
    );
    assert!(query(&reads[1].target, "post.fields").is_none());
    let stored: Value = serde_json::from_str(&t.list(0, "").await.posts[0].json).expect("JSON");
    assert_eq!(stored["data"]["note_tweet"]["text"], "the long text");
    assert_eq!(
        x_post_columns(&t, "500"),
        ("ann".into(), "Ann Example".into(), "the long text".into())
    );

    // The old names stay for every later read.
    t.sync().await;
    let reads = t.requests(BOOKMARKS);
    assert_eq!(reads.len(), 3);
    assert!(query(&reads[2].target, "tweet.fields").is_some());

    // A new engine tries the new names first again.
    t.w.restart().await;
    t.setup(Duration::from_secs(600), Duration::from_secs(60));
    t.fake().old_only = false;
    t.sync().await;
    let reads = t.requests(BOOKMARKS);
    assert_eq!(reads.len(), 4);
    assert!(query(&reads[3].target, "post.fields").is_some());
}

/// `author_username`, `author_name` and `text` of a stored post.
fn x_post_columns(t: &XWorld, post_id: &str) -> (String, String, String) {
    let db = rusqlite::Connection::open(Paths::new(t.w.root()).store()).expect("the store");
    db.query_row(
        "SELECT author_username, author_name, text FROM x_post WHERE post_id = ?1",
        [post_id],
        |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
    )
    .expect("the post")
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_post_keeps_its_own_includes_and_is_cut_above_the_limit() {
    let t = XWorld::new().await;
    t.sign_in().await;
    {
        let mut fake = t.fake();
        fake.media = vec![
            json!({"media_key": "3_1", "type": "photo", "url": "https://pbs.twimg.com/media/one.jpg", "width": 1200, "height": 800}),
            json!({"media_key": "3_2", "type": "photo", "url": "https://pbs.twimg.com/media/two.jpg"}),
            json!({"media_key": "3_9", "type": "photo", "url": "https://pbs.twimg.com/media/quoted.jpg"}),
        ];
        fake.others = vec![
            json!({"id": "900", "author_id": "3", "text": "the quoted post", "attachments": {"media_keys": ["3_9"]}}),
            json!({"id": "901", "author_id": "3", "text": "x".repeat(X_POST_JSON_MAX_BYTES)}),
        ];
        fake.bookmarks = vec![
            json!({"id": "500", "author_id": "1", "text": "short", "note_post": {"text": "the whole long text"},
                "attachments": {"media_keys": ["3_1"]}, "referenced_posts": [{"type": "quoted", "id": "900"}]}),
            json!({"id": "499", "author_id": "2", "text": "a reply", "attachments": {"media_keys": ["3_2"]},
                "referenced_posts": [{"type": "replied_to", "id": "901"}]}),
        ];
    }
    t.sync().await;
    let posts = t.list(0, "").await.posts;
    let first: Value = serde_json::from_str(&posts[0].json).expect("JSON");
    let ids = |list: &Value, field: &str| -> Vec<String> {
        list.as_array()
            .into_iter()
            .flatten()
            .map(|item| item[field].as_str().expect("an ID").to_string())
            .collect()
    };
    assert_eq!(first["data"], t.fake().bookmarks[0]);
    assert_eq!(ids(&first["includes"]["users"], "id"), ["1", "3"]);
    assert_eq!(ids(&first["includes"]["media"], "media_key"), ["3_1", "3_9"]);
    assert_eq!(ids(&first["includes"]["posts"], "id"), ["900"]);
    assert_eq!(first["includes"]["media"][0], t.fake().media[0]);
    assert_eq!(
        x_post_columns(&t, "500"),
        ("ann".into(), "Ann Example".into(), "the whole long text".into())
    );

    // The post it replies to is too large to keep: the author and its own media only.
    let second: Value = serde_json::from_str(&posts[1].json).expect("JSON");
    assert!(posts[1].json.len() <= X_POST_JSON_MAX_BYTES);
    assert_eq!(ids(&second["includes"]["users"], "id"), ["2"]);
    assert_eq!(ids(&second["includes"]["media"], "media_key"), ["3_2"]);
    assert!(second["includes"].get("posts").is_none());
    assert_eq!(x_post_columns(&t, "499"), ("bob".into(), "Bob".into(), "a reply".into()));
}

// ------------------------------------------------------------ folders

/// The folders by ID, with their counts.
async fn folder_counts(t: &XWorld) -> Vec<(String, String, u32)> {
    t.list(0, "")
        .await
        .folders
        .into_iter()
        .map(|folder| (folder.folder_id, folder.name, folder.count))
        .collect()
}

/// The reads of the posts of a folder: `(max_results, pagination_token)`.
fn folder_reads(t: &XWorld, folder_id: &str) -> Vec<(String, Option<String>)> {
    t.requests(&format!("{FOLDERS}/{folder_id}"))
        .iter()
        .map(|read| {
            (
                query(&read.target, "max_results").expect("max_results"),
                query(&read.target, "pagination_token"),
            )
        })
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_folders_are_read_in_pages_then_one_at_a_time() {
    let t = XWorld::new().await;
    t.sign_in().await;
    let all = ids_of(0..150);
    {
        let mut fake = t.fake();
        fake.bookmarks = all.iter().map(|id| bookmark(id)).collect();
        fake.folders = vec![
            ("7001".into(), "Apps".into(), all.clone()),
            // A post of the folder that is not bookmarked in the store yet.
            ("7002".into(), "Reading".into(), vec!["later".into(), all[3].clone()]),
        ];
    }
    t.sync().await;
    let counts = t
        .until("the folders", async || {
            // The folders are read one after the other: Reading last.
            let counts = folder_counts(&t).await;
            (counts.len() == 2 && counts[1].2 == 1).then_some(counts)
        })
        .await;
    assert_eq!(counts, [("7001".into(), "Apps".into(), 150), ("7002".into(), "Reading".into(), 1)]);
    assert_eq!(
        folder_reads(&t, "7001"),
        [("100".into(), None), ("100".into(), Some("p100".into()))]
    );
    assert_eq!(folder_reads(&t, "7002"), [("100".into(), None)]);
    let listed = t.list(0, "7002").await;
    assert_eq!(
        listed.posts.iter().map(|p| p.post_id.as_str()).collect::<Vec<_>>(),
        [all[3].as_str()]
    );
    assert_eq!(listed.posts[0].folder_ids, ["7001", "7002"]);
    assert_eq!(listed.folders.len(), 2, "every folder comes with a filtered list");

    // A new post in Apps, and the post of Reading bookmarked at last.
    {
        let mut fake = t.fake();
        fake.bookmarks.insert(0, bookmark("later"));
        fake.bookmarks.insert(0, bookmark("fresh"));
        fake.folders[0].2.insert(0, "fresh".into());
    }
    t.sync().await;
    let counts = t
        .until("the folders again", async || {
            let counts = folder_counts(&t).await;
            (counts[0].2 == 151 && counts[1].2 == 2).then_some(counts)
        })
        .await;
    assert_eq!(counts[1], ("7002".into(), "Reading".into(), 2));
    t.until("the read of Reading", async || (folder_reads(&t, "7002").len() == 2).then_some(()))
        .await;
    assert_eq!(folder_reads(&t, "7001")[2..], [("1".into(), None), ("1".into(), Some("p1".into()))]);
    assert_eq!(folder_reads(&t, "7002")[1..], [("1".into(), None)]);
    let later = t.list(0, "7002").await;
    assert_eq!(later.posts[0].post_id, "later");
    assert_eq!(later.posts[0].folder_ids, ["7002"]);

    // Reading is no longer listed: it goes, with its links, at the next sync
    // that brings a post.
    t.fake().folders.truncate(1);
    t.fake().bookmarks.insert(0, bookmark("newest"));
    t.sync().await;
    t.until("the folder removed", async || (folder_counts(&t).await.len() == 1).then_some(()))
        .await;
    assert!(t.list(0, "7002").await.posts.is_empty());
    let later = t.list(0, "").await.posts;
    assert!(later.iter().all(|post| !post.folder_ids.contains(&"7002".to_string())));
}

// ------------------------------------------------------------ media

#[tokio::test(flavor = "multi_thread")]
async fn e1801_photos_videos_and_gifs_are_downloaded() {
    let t = XWorld::new().await;
    t.sign_in().await;
    let video = "https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/1280x720/best.mp4?tag=12";
    {
        let mut fake = t.fake();
        fake.media = vec![
            json!({"media_key": "3_1", "type": "photo", "url": "https://pbs.twimg.com/media/one.jpg"}),
            json!({"media_key": "3_2", "type": "photo", "url": "https://pbs.twimg.com/media/two.png"}),
            json!({"media_key": "7_3", "type": "video", "preview_image_url": "https://pbs.twimg.com/ext_tw_video_thumb/1/pu/img/v.jpg",
                "variants": [
                    {"content_type": "application/x-mpegURL", "url": "https://video.twimg.com/ext_tw_video/1/pu/pl/v.m3u8"},
                    {"content_type": "video/mp4", "bit_rate": 832000, "url": "https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/640x360/low.mp4"},
                    {"content_type": "video/mp4", "bit_rate": 2176000, "url": video}]}),
            json!({"media_key": "16_4", "type": "animated_gif", "preview_image_url": "https://pbs.twimg.com/tweet_video_thumb/g.jpg",
                "variants": [{"content_type": "video/mp4", "bit_rate": 0, "url": "https://video.twimg.com/tweet_video/g.mp4"}]}),
        ];
        fake.bookmarks = vec![
            json!({"id": "501", "author_id": "1", "text": "photos", "attachments": {"media_keys": ["3_1", "3_2"]}}),
            json!({"id": "500", "author_id": "1", "text": "moving", "attachments": {"media_keys": ["7_3", "16_4"]}}),
        ];
    }
    t.sync().await;
    let list = t.media_done().await;
    let media: Vec<(&str, &str, u64)> = list
        .posts
        .iter()
        .flat_map(|post| post.media.iter().map(|m| (m.media_key.as_str(), m.state.as_str(), m.bytes)))
        .collect();
    let photo_bytes = |url: &str| format!("image of {url}").len() as u64;
    assert_eq!(
        media,
        [
            ("3_1", "stored", photo_bytes("https://pbs.twimg.com/media/one.jpg")),
            ("3_2", "stored", photo_bytes("https://pbs.twimg.com/media/two.png")),
            ("7_3", "stored", 2_000_000),
            ("16_4", "stored", 2_000_000)
        ]
    );

    // One file at a time, newest post first: the address of each, and the
    // picture of a video after it.
    let runs = t.curl_runs();
    let urls: Vec<&str> = runs.iter().map(|run| run.last().expect("a URL").as_str()).collect();
    assert_eq!(
        urls,
        [
            "https://pbs.twimg.com/media/one.jpg",
            "https://pbs.twimg.com/media/two.png",
            video,
            "https://pbs.twimg.com/ext_tw_video_thumb/1/pu/img/v.jpg",
            "https://video.twimg.com/tweet_video/g.mp4",
            "https://pbs.twimg.com/tweet_video_thumb/g.jpg"
        ]
    );
    let dir = t.state().join("x-media");
    let part = &runs[0][runs[0].len() - 2];
    assert!(part.starts_with(&dir.display().to_string()), "{part}");
    let max_filesize = X_MEDIA_MAX_BYTES.to_string();
    let expected = [
        "-q",
        "--fail",
        "--silent",
        "--show-error",
        "--globoff",
        "--proto",
        "=https",
        "--max-filesize",
        max_filesize.as_str(),
        "--max-time",
        "600",
        "-o",
        part.as_str(),
        "https://pbs.twimg.com/media/one.jpg",
    ];
    assert_eq!(runs[0], expected);

    assert_eq!(std::fs::metadata(&dir).expect("x-media").permissions().mode() & 0o777, 0o700);
    let mut names: Vec<String> = std::fs::read_dir(&dir)
        .expect("x-media")
        .map(|entry| {
            let entry = entry.expect("an entry");
            assert_eq!(entry.metadata().expect("its mode").permissions().mode() & 0o777, 0o600);
            entry.file_name().to_string_lossy().into_owned()
        })
        .collect();
    names.sort();
    assert_eq!(
        names,
        ["16_4-preview.jpg", "16_4.mp4", "3_1.jpg", "3_2.png", "7_3-preview.jpg", "7_3.mp4"]
    );

    let photo = t.media("3_1", 0, false).await.expect("the photo");
    assert_eq!(
        (photo.media_type.as_str(), photo.total_bytes, photo.data),
        (
            "image/jpeg",
            photo_bytes("https://pbs.twimg.com/media/one.jpg"),
            b"image of https://pbs.twimg.com/media/one.jpg".to_vec()
        )
    );
    assert_eq!(t.media("3_2", 0, false).await.expect("the png").media_type, "image/png");
    let preview = t.media("7_3", 0, true).await.expect("the picture of the video");
    assert_eq!(preview.media_type, "image/jpeg");
    assert_eq!(
        preview.data,
        b"image of https://pbs.twimg.com/ext_tw_video_thumb/1/pu/img/v.jpg".to_vec()
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_read_x_media_gives_a_video_in_chunks() {
    let t = XWorld::new().await;
    t.sign_in().await;
    {
        let mut fake = t.fake();
        fake.media = vec![json!({"media_key": "7_3", "type": "video",
            "variants": [{"content_type": "video/mp4", "bit_rate": 1, "url": "https://video.twimg.com/v.mp4"}]})];
        fake.bookmarks = vec![json!({"id": "500", "author_id": "1", "text": "a video", "attachments": {"media_keys": ["7_3"]}})];
    }
    t.sync().await;
    t.media_done().await;
    let mut offset = 0;
    let mut lengths = Vec::new();
    while offset < 2_000_000 {
        let chunk = t.media("7_3", offset, false).await.expect("a chunk");
        assert_eq!(
            (chunk.media_key.as_str(), chunk.offset, chunk.total_bytes, chunk.media_type.as_str()),
            ("7_3", offset, 2_000_000, "video/mp4")
        );
        assert!(chunk.data.iter().all(|&byte| byte == 0));
        lengths.push(chunk.data.len());
        offset += chunk.data.len() as u64;
    }
    assert_eq!(lengths, [X_MEDIA_CHUNK, X_MEDIA_CHUNK, 2_000_000 - 2 * X_MEDIA_CHUNK]);
    assert!(t.media("7_3", 2_000_000, false).await.expect("the end").data.is_empty());
    assert_eq!(refused(t.media("7_3", 2_000_001, false).await).0, ErrorCode::InvalidArgument);
    let not_here = (ErrorCode::NotFound, "This media is not on the host.".to_string());
    assert_eq!(refused(t.media("7_3", 0, true).await), not_here, "this video has no picture");
    assert_eq!(refused(t.media("3_404", 0, false).await), not_here);
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_media_not_allowed_too_large_or_failing() {
    let t = XWorld::new().await;
    t.sign_in().await;
    {
        let mut fake = t.fake();
        fake.media = vec![
            json!({"media_key": "3_1", "type": "photo", "url": "https://evil.example.com/media/one.jpg"}),
            json!({"media_key": "3_2", "type": "photo", "url": "http://pbs.twimg.com/media/plain.jpg"}),
            json!({"media_key": "7_3", "type": "video", "preview_image_url": "https://pbs.twimg.com/p.jpg",
                "variants": [{"content_type": "video/mp4", "bit_rate": 1, "url": "https://video.twimg.com/huge.mp4"}]}),
            json!({"media_key": "3_4", "type": "photo", "url": "https://pbs.twimg.com/media/broken.jpg"}),
        ];
        fake.bookmarks = vec![json!({"id": "500", "author_id": "1", "text": "media",
            "attachments": {"media_keys": ["3_1", "3_2", "7_3", "3_4"]}})];
    }
    let states = async || -> Vec<String> { t.list(0, "").await.posts[0].media.iter().map(|m| m.state.clone()).collect() };
    let broken_runs = || {
        t.curl_runs()
            .iter()
            .filter(|run| run.last().is_some_and(|url| url.contains("broken")))
            .count()
    };
    // The broken medium is tried at each sync, three times, then `failed`.
    for (sync, broken) in [(1, "waiting"), (2, "waiting"), (3, "failed")] {
        t.sync().await;
        let expected = ["failed", "failed", "too_large", broken];
        t.until("a try of the broken medium", async || {
            (broken_runs() == sync && states().await == expected).then_some(())
        })
        .await;
    }
    // Nothing is tried again; no address of another host reached curl.
    t.sync().await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let runs = t.curl_runs();
    assert_eq!(runs.len(), 4, "{runs:?}");
    assert!(runs.iter().all(|run| {
        run.last()
            .is_some_and(|url| url.starts_with("https://video.twimg.com/huge") || url.starts_with("https://pbs.twimg.com/media/broken"))
    }));
    let names: Vec<_> = std::fs::read_dir(t.state().join("x-media"))
        .expect("x-media")
        .map(|entry| entry.expect("an entry").file_name())
        .collect();
    assert!(names.is_empty(), "no part is left: {names:?}");
    assert_eq!(refused(t.media("7_3", 0, false).await).0, ErrorCode::NotFound);
}

// ------------------------------------------------------------ the list

#[tokio::test(flavor = "multi_thread")]
async fn e1801_list_x_posts_pages_by_seq_under_its_byte_limit() {
    let t = XWorld::new().await;
    t.sign_in().await;
    // Posts of about 200,000 bytes: three fit in X_POST_LIST_BYTES.
    t.fake().bookmarks = ids_of(0..7)
        .iter()
        .map(|id| json!({"id": id, "author_id": "1", "text": "long", "note_post": {"text": "n".repeat(200_000)}}))
        .collect();
    t.sync().await;
    let mut pages = Vec::new();
    let mut before_seq = 0;
    loop {
        let page = t.list(before_seq, "").await;
        let bytes: usize = page.posts.iter().map(|post| post.json.len()).sum();
        assert!(bytes <= X_POST_LIST_BYTES);
        let account = page.account.expect("the account");
        assert_eq!((account.signed_in, account.post_count), (true, 7));
        pages.push(page.posts.iter().map(|post| post.post_id.clone()).collect::<Vec<_>>());
        if !page.more {
            break;
        }
        before_seq = page.posts.last().expect("a post").seq;
    }
    let all = ids_of(0..7);
    assert_eq!(pages, [all[0..3].to_vec(), all[3..6].to_vec(), all[6..7].to_vec()]);
    assert!(t.list(0, "no-such-folder").await.posts.is_empty());
}

// ------------------------------------------------------------ the review of E1801

/// Point 1: the folders cost a read each, so only a sync that brought a
/// post reads them (4.4), and the first sync.
#[tokio::test(flavor = "multi_thread")]
async fn e1801_folders_are_read_only_after_a_sync_that_brought_a_post() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().folders = vec![("7001".into(), "Apps".into(), Vec::new())];
    // The first sync, with no bookmark at all, reads them.
    assert_eq!(t.sync().await.new_posts, 0);
    t.until("the folders", async || (folder_counts(&t).await.len() == 1).then_some(()))
        .await;
    t.fake().bookmarks = vec![bookmark("500")];
    t.fake().folders[0].2 = vec!["500".into()];
    t.sync().await;
    t.until("the link", async || (folder_counts(&t).await[0].2 == 1).then_some(()))
        .await;

    // Nothing new: one read in all, and no folder is read.
    let before = t.x.requests().len();
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 1));
    tokio::time::sleep(Duration::from_millis(500)).await;
    let after = t.x.requests();
    assert_eq!(
        after.len(),
        before + 1,
        "{:?}",
        after[before..].iter().map(|r| &r.target).collect::<Vec<_>>()
    );
    assert_eq!(after[before].path(), BOOKMARKS);

    // A new post: the folders again.
    t.fake().bookmarks.insert(0, bookmark("501"));
    t.fake().folders[0].2.insert(0, "501".into());
    t.sync().await;
    t.until("the new link", async || (folder_counts(&t).await[0].2 == 2).then_some(()))
        .await;
}

/// Point 2: a walk ends at a `next_token` it used already, and at a page
/// with no data, whatever X sends.
#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_walk_ends_at_a_token_it_used_or_a_page_with_no_data() {
    let t = XWorld::new().await;
    t.sign_in().await;
    let users = t.fake().users.clone();
    let page = |ids: &[&str], next: &str| {
        let data: Vec<Value> = ids.iter().map(|id| bookmark(id)).collect();
        Reply::json(&json!({"data": data, "includes": {"users": users}, "meta": {"next_token": next}}))
    };
    let folder_page = |id: &str, name: &str| Reply::json(&json!({"data": [{"id": id, "name": name}], "meta": {"next_token": "same"}}));
    {
        let mut fake = t.fake();
        fake.bookmark_replies
            .extend([Some(page(&["500", "499"], "loop")), Some(page(&["498"], "loop"))]);
        fake.folder_list_replies
            .extend([folder_page("7001", "Apps"), folder_page("7002", "Reading")]);
        fake.folders = vec![
            ("7001".into(), "Apps".into(), vec!["500".into()]),
            ("7002".into(), "Reading".into(), vec!["499".into()]),
        ];
    }
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (3, 3));
    assert_eq!(t.requests(BOOKMARKS).len(), 2);
    assert_eq!(t.ids().await, ["500", "499", "498"]);
    let counts = t
        .until("the folders", async || {
            let counts = folder_counts(&t).await;
            (counts.len() == 2 && counts.iter().all(|folder| folder.2 == 1)).then_some(counts)
        })
        .await;
    assert_eq!(counts[0].0, "7001");
    assert_eq!(t.requests(FOLDERS).len(), 2, "the folder list ends at the token it used");

    // A page with no data ends the walk, though it names a next page.
    t.fake().bookmarks = vec![bookmark("501")];
    t.fake().bookmark_replies.push_back(Some(Reply::json(
        &json!({"data": [], "meta": {"result_count": 0, "next_token": "more"}}),
    )));
    let sync = t.sync().await;
    assert_eq!(
        (sync.new_posts, sync.reads, sync.account.expect("account").problem.as_str()),
        (0, 0, "")
    );
    assert_eq!(t.requests(BOOKMARKS).len(), 3);
}

/// Point 4: a 400 that names only `expansions` is no change of names.
#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_400_naming_only_expansions_keeps_the_new_names() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = vec![bookmark("500")];
    t.fake().bookmark_replies.push_back(Some(Reply::json_status(
        400,
        &json!({"errors": [{"parameters": {"expansions": ["author_id"]},
            "message": "The `expansions` query parameter value [author_id] is not one of [attachments.media_keys]"}],
            "title": "Invalid Request", "detail": "One or more parameters to your request was invalid."}),
    )));
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 0));
    assert_eq!(
        sync.account.expect("account").problem,
        "X said: One or more parameters to your request was invalid."
    );
    assert_eq!(t.requests(BOOKMARKS).len(), 1, "no read again by the old names");
    assert_eq!(t.sync().await.new_posts, 1);
    let reads = t.requests(BOOKMARKS);
    assert!(query(&reads[1].target, "post.fields").is_some());
}

/// Point 5: X refuses the place where the first sync stopped: its older
/// posts are read at the next sync, from the newest, after the new ones.
#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_refused_place_of_the_first_sync_reads_it_again_from_the_newest() {
    let t = XWorld::new().await;
    t.sign_in().await;
    let all = ids_of(0..250);
    t.fake().bookmarks = all.iter().map(|id| bookmark(id)).collect();
    let wait = Reply::json_status(429, &json!({"title": "Too Many Requests"}));
    t.fake().bookmark_replies.extend([None, Some(wait)]);
    assert_eq!(t.sync().await.new_posts, 100);
    t.fake().bookmark_replies.push_back(Some(Reply::json_status(
        400,
        &json!({"errors": [{"parameters": {"pagination_token": ["p100"]}, "message": "The `pagination_token` query parameter value [p100] is not valid"}],
            "title": "Invalid Request", "detail": "One or more parameters to your request was invalid."}),
    )));
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (0, 0));
    assert_eq!(t.x_file()["first_restart_seq"].as_i64(), Some((1 << 32) - 100));

    // Two new bookmarks meanwhile: read first, one at a time, then the first
    // sync from the newest, passing the posts it has.
    for id in ["new-2", "new-1"] {
        t.fake().bookmarks.insert(0, bookmark(id));
    }
    let sync = t.sync().await;
    assert_eq!((sync.new_posts, sync.reads), (152, 3 + 252));
    assert_eq!(sync.account.expect("account").problem, "");
    let pages: Vec<(Option<String>, Option<String>)> = t.requests(BOOKMARKS)[3..]
        .iter()
        .map(|read| (query(&read.target, "max_results"), query(&read.target, "pagination_token")))
        .collect();
    assert_eq!(
        pages,
        [
            (Some("1".into()), None),
            (Some("1".into()), Some("p1".into())),
            (Some("1".into()), Some("p2".into())),
            (Some("100".into()), None),
            (Some("100".into()), Some("p100".into())),
            (Some("100".into()), Some("p200".into()))
        ]
    );
    let mut expected = vec!["new-1".to_string(), "new-2".to_string()];
    expected.extend(all);
    assert_eq!(t.ids().await, expected);
    assert!(t.x_file()["first_restart_seq"].is_null());
    assert_eq!(t.sync().await.reads, 1);
}

/// Point 6: a 401 for a token that a sign-in replaced meanwhile leaves the
/// new sign-in as it is.
#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_late_401_does_not_undo_a_new_sign_in() {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = vec![bookmark("500")];
    let hold = Arc::new(Hold::default());
    let _open = OpenAtEnd(hold.clone());
    t.fake().hold = Some(hold.clone());
    t.fake().bookmark_replies.push_back(Some(Reply::json_status(
        401,
        &json!({"title": "Unauthorized", "detail": "Unauthorized"}),
    )));
    let (sync, account) = tokio::join!(t.sync(), async {
        t.until("the read", async || hold.began.load(Ordering::SeqCst).then_some(())).await;
        let account = t.sign_in().await;
        hold.open();
        account
    });
    assert!(account.signed_in);
    let after = sync.account.expect("account");
    assert_eq!((after.signed_in, after.problem.as_str()), (true, ""));
    let file = t.x_file();
    assert_eq!(
        (file["access_token"].as_str(), file["refresh_token"].as_str()),
        (Some("access-2"), Some("refresh-2"))
    );
    assert_eq!(t.sync().await.new_posts, 1);
}

/// Point 7: a video's picture is a `.jpg` of X, else it is left out; a key
/// that could name another key's picture is not downloaded.
#[tokio::test(flavor = "multi_thread")]
async fn e1801_a_picture_that_is_not_a_jpg_is_left_out() {
    let t = XWorld::new().await;
    t.sign_in().await;
    {
        let mut fake = t.fake();
        fake.media = vec![
            json!({"media_key": "7_1", "type": "video", "preview_image_url": "https://pbs.twimg.com/thumb/p.png",
                "variants": [{"content_type": "video/mp4", "bit_rate": 1, "url": "https://video.twimg.com/v.mp4"}]}),
            json!({"media_key": "3_2-preview", "type": "photo", "url": "https://pbs.twimg.com/media/two.jpg"}),
        ];
        fake.bookmarks = vec![json!({"id": "500", "author_id": "1", "text": "media",
            "attachments": {"media_keys": ["7_1", "3_2-preview"]}})];
    }
    t.sync().await;
    let list = t.media_done().await;
    let states: Vec<(&str, &str)> = list.posts[0]
        .media
        .iter()
        .map(|m| (m.media_key.as_str(), m.state.as_str()))
        .collect();
    assert_eq!(states, [("7_1", "stored"), ("3_2-preview", "failed")]);
    let urls: Vec<String> = t.curl_runs().iter().map(|run| run.last().expect("a URL").clone()).collect();
    assert_eq!(urls, ["https://video.twimg.com/v.mp4"]);
    assert_eq!(t.media("7_1", 0, false).await.expect("the video").total_bytes, 2_000_000);
    assert_eq!(
        refused(t.media("7_1", 0, true).await),
        (ErrorCode::NotFound, "This media is not on the host.".to_string())
    );
}

// ------------------------------------------------------------ the guard

fn every_command() -> Vec<Body> {
    vec![
        Body::BeginXLogin(pb::BeginXLogin { redirect_port: 47_615 }),
        Body::FinishXLogin(pb::FinishXLogin::default()),
        Body::SignOutX(pb::SignOutX {}),
        Body::ReadXAccount(pb::ReadXAccount {}),
        Body::SyncX(pb::SyncX {}),
        Body::ListXPosts(pb::ListXPosts::default()),
        Body::ReadXMedia(pb::ReadXMedia::default()),
    ]
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_cli_is_refused_for_each_command() {
    let t = XWorld::new().await;
    for body in every_command() {
        assert_eq!(
            refused(t.exec(&cli(), body.clone()).await),
            (ErrorCode::FailedPrecondition, "Use the app.".to_string()),
            "{body:?}"
        );
    }
    assert!(t.x.requests().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_only_an_approver_signs_in_and_out() {
    let t = XWorld::new().await;
    let phone = app();
    let from_mac = (ErrorCode::FailedPrecondition, "Do this from Bastion on a Mac.".to_string());
    for body in &every_command()[..3] {
        assert_eq!(refused(t.exec(&phone, body.clone()).await), from_mac, "{body:?}");
    }
    // The phone reads the account and the posts, and starts a sync.
    assert!(matches!(
        t.exec(&phone, Body::ReadXAccount(pb::ReadXAccount {})).await,
        Ok(Outcome::XAccount(_))
    ));
    assert!(matches!(
        t.exec(&phone, Body::ListXPosts(pb::ListXPosts::default())).await,
        Ok(Outcome::XPosts(_))
    ));
    t.sign_in().await;
    assert!(matches!(t.exec(&phone, Body::SyncX(pb::SyncX {})).await, Ok(Outcome::XSync(_))));
    assert!(matches!(
        t.exec(&t.mac, Body::SignOutX(pb::SignOutX {})).await,
        Ok(Outcome::XAccount(_))
    ));
}

#[test]
fn e1801_every_command_needs_protocol_2() {
    for body in every_command() {
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        let error = bastion_net::version::check_command(1, &command).expect_err("version 1");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument, "This command needs protocol 2.")
        );
        assert!(bastion_net::version::check_command(2, &command).is_ok());
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1801_no_token_code_or_verifier_reaches_the_log() {
    support::log_capture();
    let t = XWorld::new().await;
    t.fake().expires_in = 30;
    t.sign_in().await;
    t.fake().bookmarks = vec![bookmark("500")];
    t.fake().bookmark_replies.push_back(Some(Reply::json_status(
        401,
        &json!({"title": "Unauthorized", "detail": "Unauthorized"}),
    )));
    // A refresh, then a 401: the paths that log.
    t.sync().await;
    let verifier = form(&t.requests("/2/oauth2/token")[0].text())["code_verifier"].clone();
    let log = support::log_text();
    for secret in ["access-1", "refresh-1", "access-2", "refresh-2", "test-code", verifier.as_str()] {
        assert!(!log.contains(secret), "{secret} is in the log");
    }
}

// ------------------------------------------------------------ read and categories (E1804)

/// `mark_x_post` (CONTRACTS-18.md 11.3) from `caller`.
async fn mark(t: &XWorld, caller: &Caller, post_id: &str, mark: Option<pb::mark_x_post::Mark>) -> Result<pb::XPosts, pb::Error> {
    let body = Body::MarkXPost(pb::MarkXPost {
        post_id: post_id.into(),
        mark,
    });
    t.exec(caller, body).await.map(|outcome| match outcome {
        Outcome::XPosts(posts) => posts,
        other => panic!("x_posts: {other:?}"),
    })
}

fn read(read: bool) -> Option<pb::mark_x_post::Mark> {
    Some(pb::mark_x_post::Mark::Read(read))
}

fn category(name: &str) -> Option<pb::mark_x_post::Mark> {
    Some(pb::mark_x_post::Mark::Category(name.into()))
}

/// `(name, count, unread)` of each category of an answer.
fn categories(posts: &pb::XPosts) -> Vec<(String, u32, u32)> {
    posts.categories.iter().map(|c| (c.name.clone(), c.count, c.unread)).collect()
}

/// A world with the posts 503 (newest) to 501, synced from the fake X.
async fn three_posts() -> XWorld {
    let t = XWorld::new().await;
    t.sign_in().await;
    t.fake().bookmarks = ["503", "502", "501"].iter().map(|id| bookmark(id)).collect();
    assert_eq!(t.sync().await.new_posts, 3);
    t
}

#[tokio::test(flavor = "multi_thread")]
async fn e1804_a_post_is_marked_read_and_unread_and_keeps_its_first_read_time() {
    let t = three_posts().await;
    let first = t.list(0, "").await;
    assert_eq!(first.unread, 3);
    assert!(first.posts.iter().all(|post| post.read_ms == 0 && post.category.is_empty()));

    let before = bastion_now_ms();
    let answer = mark(&t, &app(), "502", read(true)).await.expect("marked");
    assert_eq!(answer.posts.len(), 1);
    let post = &answer.posts[0];
    assert_eq!(post.post_id, "502");
    assert!(post.read_ms >= before && post.read_ms <= bastion_now_ms(), "{}", post.read_ms);
    assert_eq!(post.json, first.posts[1].json, "the post as X sent it is the same");
    assert_eq!((answer.unread, answer.more), (2, false));
    assert!(answer.account.is_some_and(|account| account.signed_in));

    // Read again: the first time stays.
    let again = mark(&t, &app(), "502", read(true)).await.expect("again");
    assert_eq!(again.posts[0].read_ms, post.read_ms);

    let unread = mark(&t, &app(), "502", read(false)).await.expect("unread");
    assert_eq!((unread.posts[0].read_ms, unread.unread), (0, 3));
}

#[tokio::test(flavor = "multi_thread")]
async fn e1804_a_category_is_trimmed_takes_the_spelling_in_use_and_is_cleared_by_empty() {
    let t = three_posts().await;
    let answer = mark(&t, &app(), "503", category("  Rust tools \n")).await.expect("filed");
    assert_eq!(answer.posts[0].category, "Rust tools");
    assert_eq!(categories(&answer), [("Rust tools".to_string(), 1, 1)]);

    let answer = mark(&t, &app(), "501", category("rust TOOLS")).await.expect("filed");
    assert_eq!(answer.posts[0].category, "Rust tools", "the spelling in use");
    mark(&t, &app(), "501", read(true)).await.expect("read");
    let answer = mark(&t, &app(), "502", category("design")).await.expect("filed");
    assert_eq!(
        categories(&answer),
        [("design".to_string(), 1, 1), ("Rust tools".to_string(), 2, 1)],
        "by name, its case ignored"
    );

    // A post alone in its category may change its spelling.
    let answer = mark(&t, &app(), "502", category("Design")).await.expect("renamed");
    assert_eq!(answer.posts[0].category, "Design");

    let answer = mark(&t, &app(), "502", category("  ")).await.expect("cleared");
    assert_eq!(answer.posts[0].category, "");
    assert_eq!(categories(&answer), [("Rust tools".to_string(), 2, 1)]);

    // Exactly the limit is kept.
    let longest = "é".repeat(bastion_core::limits::X_CATEGORY_MAX_BYTES / 2);
    assert_eq!(
        mark(&t, &app(), "502", category(&longest)).await.expect("kept").posts[0].category,
        longest
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e1804_a_wrong_mark_is_refused_and_changes_nothing() {
    let t = three_posts().await;
    let invalid = |message: &str| (ErrorCode::InvalidArgument, message.to_string());
    assert_eq!(refused(mark(&t, &app(), "503", None).await), invalid("Say what to mark."));
    assert_eq!(
        refused(mark(&t, &app(), "503", category("two\nlines with a tab\t")).await),
        invalid("A category is one line of text.")
    );
    let too_long = "a".repeat(bastion_core::limits::X_CATEGORY_MAX_BYTES + 1);
    assert_eq!(
        refused(mark(&t, &app(), "503", category(&too_long)).await),
        invalid("This category is too long.")
    );
    assert_eq!(
        refused(mark(&t, &app(), "999", read(true)).await),
        (ErrorCode::NotFound, "This post is not on this Mac.".to_string())
    );
    assert_eq!(
        refused(mark(&t, &app(), "999", category("x")).await),
        (ErrorCode::NotFound, "This post is not on this Mac.".to_string())
    );
    assert_eq!(
        refused(mark(&t, &cli(), "503", read(true)).await),
        (ErrorCode::FailedPrecondition, "Use the app.".to_string())
    );
    let list = t.list(0, "").await;
    assert_eq!(list.unread, 3);
    assert!(list.categories.is_empty());
    assert!(list.posts.iter().all(|post| post.read_ms == 0 && post.category.is_empty()));
}

#[tokio::test(flavor = "multi_thread")]
async fn e1804_the_filters_and_a_sync_after_a_mark_keep_the_marks() {
    let t = three_posts().await;
    mark(&t, &app(), "503", read(true)).await.expect("read");
    mark(&t, &app(), "503", category("Ideas")).await.expect("filed");
    mark(&t, &app(), "501", category("ideas")).await.expect("filed");
    let filtered = async |category: &str, unread: bool| -> Vec<String> {
        let list = Body::ListXPosts(pb::ListXPosts {
            category: category.into(),
            unread,
            ..Default::default()
        });
        match t.exec(&app(), list).await {
            Ok(Outcome::XPosts(posts)) => posts.posts.into_iter().map(|post| post.post_id).collect(),
            other => panic!("x_posts: {other:?}"),
        }
    };
    assert_eq!(filtered("", true).await, ["502", "501"]);
    assert_eq!(filtered("IDEAS", false).await, ["503", "501"]);
    assert_eq!(filtered("ideas", true).await, ["501"]);
    assert!(filtered("none", false).await.is_empty());

    // A new bookmark comes unread, with no category; the marks stay.
    t.fake().bookmarks.insert(0, bookmark("504"));
    assert_eq!(t.sync().await.new_posts, 1);
    let list = t.list(0, "").await;
    let marks: Vec<(&str, bool, &str)> = list
        .posts
        .iter()
        .map(|post| (post.post_id.as_str(), post.read_ms > 0, post.category.as_str()))
        .collect();
    assert_eq!(
        marks,
        [
            ("504", false, ""),
            ("503", true, "Ideas"),
            ("502", false, ""),
            ("501", false, "Ideas")
        ]
    );
    assert_eq!((list.unread, categories(&list)), (3, vec![("Ideas".to_string(), 2, 1)]));
}

#[test]
fn e1804_mark_x_post_needs_protocol_2() {
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::MarkXPost(pb::MarkXPost::default())),
    };
    let error = bastion_net::version::check_command(1, &command).expect_err("version 1");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::InvalidArgument, "This command needs protocol 2.")
    );
    assert!(bastion_net::version::check_command(2, &command).is_ok());
}
