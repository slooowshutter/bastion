//! Card E1801. Signing in to X and the bookmarks, with their folders and
//! media (CONTRACTS-18.md sections 3 and 4). The tables are
//! `bastion_store::x_posts`; the account and its tokens are `state/x.json`
//! (`account.rs`); the calls to X are `api.rs`; the sync `sync.rs`, then
//! in the background the folders (`folders.rs`) and the media (`media.rs`).
//!
//! Every token, the code and the verifier are `Secret`s: never in a log
//! line, an error or an answer.

mod account;
mod api;
mod folders;
mod media;
mod sync;

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::time::Duration;

use base64::Engine as _;
use bastion_core::limits::{X_CATEGORY_MAX_BYTES, X_LOGIN_PORT, X_LOGIN_WAIT, X_POST_LIST_BYTES, X_SYNC_WAIT};
use bastion_core::{EngineError, Secret};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use ring::rand::{SecureRandom, SystemRandom};
use sha2::{Digest, Sha256};
use tokio::sync::watch;
use tokio::time::Instant;

use crate::engine::{Engine, Inner, failed, now_ms};

const NO_CLIENT_ID: &str = "Paste the Client ID of your X app in the Vault first.";
const TOO_OLD: &str = "This sign-in is too old. Sign in again.";
const NOT_SIGNED_IN: &str = "Sign in to X in Settings → Vault.";

/// What a sign-in asks of X (3.2): reading posts, users and bookmarks, and a
/// refresh token.
const SCOPE: &str = "tweet.read%20users.read%20bookmark.read%20offline.access";

/// Where this engine reaches X, and its waits. Production is X itself;
/// `Engine::set_x_setup` gives a test its fake X on this Mac.
#[derive(Clone)]
struct Setup {
    /// The API and the token address: `https://api.x.com`.
    api: String,
    /// The page of the sign-in: `https://x.com`.
    web: String,
    /// The program that downloads the media (4.5).
    curl: PathBuf,
    login_wait: Duration,
    sync_wait: Duration,
}

impl Default for Setup {
    fn default() -> Setup {
        Setup {
            api: "https://api.x.com".into(),
            web: "https://x.com".into(),
            curl: "/usr/bin/curl".into(),
            login_wait: X_LOGIN_WAIT,
            sync_wait: X_SYNC_WAIT,
        }
    }
}

impl Setup {
    /// A test's X on this Mac speaks `http`.
    fn loopback(&self) -> bool {
        self.api.starts_with("http://127.0.0.1:")
    }
}

/// The sign-in that was begun and not finished (3.2 step 2).
struct Pending {
    state: String,
    verifier: Secret,
    client_id: Secret,
    until: Instant,
}

/// The answer of a sync, for the `sync_x` that started it and those that
/// joined it.
type SyncAnswer = Option<Result<pb::XSync, EngineError>>;

/// What the engine keeps for X beside `x.json`.
#[derive(Default)]
struct XState {
    setup: Mutex<Setup>,
    /// One pending sign-in; a new begin replaces it.
    pending: Mutex<Option<Pending>>,
    /// The sync that runs now: a `sync_x` that comes meanwhile waits for its
    /// answer (4.1).
    running: Mutex<Option<watch::Receiver<SyncAnswer>>>,
    /// X refused the new field names (4.3): the old ones until the engine
    /// restarts.
    old_names: AtomicBool,
    /// Held for each change of `x.json`, the refresh of its token included,
    /// so two refreshes never run at once (3.3).
    file: tokio::sync::Mutex<()>,
    /// The folders and the media: one pass at a time on a host (4.4, 4.5).
    background: tokio::sync::Mutex<()>,
    /// A sync ended since the pass began: one more pass.
    again: AtomicBool,
    /// A sync that brought a post asks for the folders in the next pass.
    folders: AtomicBool,
}

/// The state of this card for each engine. `Inner` has no field for it, and
/// this card may not change `engine.rs`: the state lives beside the engine,
/// and goes with it.
static ALL: Mutex<Vec<(Weak<Inner>, Arc<XState>)>> = Mutex::new(Vec::new());

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Engine {
    /// Where this engine reaches X: `api` for the API and the token, `web`
    /// for the sign-in page, `curl` for the media, and the waits of a
    /// sign-in and of a sync. A test gives its fake X on this Mac.
    #[doc(hidden)]
    pub fn set_x_setup(&self, api: &str, web: &str, curl: &Path, login_wait: Duration, sync_wait: Duration) {
        *lock(&self.x_state().setup) = Setup {
            api: api.to_string(),
            web: web.to_string(),
            curl: curl.to_path_buf(),
            login_wait,
            sync_wait,
        };
    }

    fn x_state(&self) -> Arc<XState> {
        let mut all = lock(&ALL);
        all.retain(|(engine, _)| engine.strong_count() > 0);
        let me = Arc::as_ptr(&self.inner);
        if let Some((_, state)) = all.iter().find(|(engine, _)| std::ptr::eq(engine.as_ptr(), me)) {
            return state.clone();
        }
        let state = Arc::new(XState::default());
        all.push((Arc::downgrade(&self.inner), state.clone()));
        state
    }

    fn x_setup(&self) -> Setup {
        lock(&self.x_state().setup).clone()
    }

    /// The Client ID of the Vault, read off the async threads.
    async fn x_client_id(&self) -> Result<Option<Secret>, EngineError> {
        let engine = self.clone();
        tokio::task::spawn_blocking(move || engine.vault_value("x_client_id"))
            .await
            .map_err(|error| EngineError::internal("the read of the Vault", error))
    }

    /// `begin_x_login` (3.2). Approver only: the guard checked it.
    pub(crate) async fn begin_x_login(&self, begin: pb::BeginXLogin) -> Result<pb::XLogin, EngineError> {
        if begin.redirect_port != u32::from(X_LOGIN_PORT) {
            return Err(EngineError::invalid(format!("redirect_port must be {X_LOGIN_PORT}")));
        }
        let client_id = self
            .x_client_id()
            .await?
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, NO_CLIENT_ID))?;
        let setup = self.x_setup();
        let verifier = Secret::new(random_text()?);
        let challenge = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.expose().as_bytes()));
        let state = random_text()?;
        let redirect_uri = redirect_uri();
        let authorize_url = format!(
            "{}/i/oauth2/authorize?response_type=code&client_id={}&redirect_uri={}&scope={SCOPE}&state={state}&code_challenge={challenge}&code_challenge_method=S256",
            setup.web,
            api::query_value(client_id.expose()),
            api::query_value(&redirect_uri),
        );
        *lock(&self.x_state().pending) = Some(Pending {
            state,
            verifier,
            client_id,
            until: Instant::now() + setup.login_wait,
        });
        Ok(pb::XLogin {
            authorize_url,
            redirect_uri,
        })
    }

    /// `finish_x_login` (3.2). Approver only: the guard checked it. The
    /// pending sign-in is used once, good or not.
    pub(crate) async fn finish_x_login(&self, finish: pb::FinishXLogin) -> Result<pb::XAccount, EngineError> {
        let pending = lock(&self.x_state().pending).take();
        let Some(pending) = pending.filter(|pending| pending.state == finish.state && Instant::now() < pending.until) else {
            return Err(failed(ErrorCode::FailedPrecondition, TOO_OLD));
        };
        let setup = self.x_setup();
        let code = Secret::new(finish.code);
        let tokens = api::exchange_code(&setup, &pending.client_id, &code, &pending.verifier, &redirect_uri()).await?;
        let user = api::read_me(&setup, &tokens.access_token).await?;
        self.x_signed_in(user, tokens).await?;
        self.x_account().await
    }

    /// `sign_out_x` (3.3). Approver only: the guard checked it. X is not
    /// told: a Native App has no secret to revoke a token with.
    pub(crate) async fn sign_out_x(&self) -> Result<pb::XAccount, EngineError> {
        self.x_remove_file().await?;
        self.x_account().await
    }

    /// `read_x_account` (3.3).
    pub(crate) async fn read_x_account(&self) -> Result<pb::XAccount, EngineError> {
        self.x_account().await
    }

    /// `sync_x` (4.1): one sync at a time on a host. It runs in a task of its
    /// own, so it ends and keeps what it read when the caller goes away; a
    /// `sync_x` that comes meanwhile gets the same answer.
    pub(crate) async fn sync_x(&self) -> Result<pb::XSync, EngineError> {
        let state = self.x_state();
        let mut answer = {
            let mut running = lock(&state.running);
            match running.as_ref() {
                Some(answer) => answer.clone(),
                None => {
                    let (send, answer) = watch::channel(None);
                    *running = Some(answer.clone());
                    let (engine, state) = (self.clone(), state.clone());
                    tokio::spawn(async move {
                        let result = engine.run_x_sync().await;
                        *lock(&state.running) = None;
                        send.send_replace(Some(result));
                    });
                    answer
                }
            }
        };
        let ended = answer.wait_for(Option::is_some).await.map(|ended| (*ended).clone());
        match ended {
            Ok(result) => result.unwrap_or_else(|| Err(EngineError::internal("sync_x", "no answer"))),
            Err(_) => {
                // The task of the sync is gone without its answer: the next `sync_x` starts one.
                let mut running = lock(&state.running);
                if running.as_ref().is_some_and(|running| running.same_channel(&answer)) {
                    *running = None;
                }
                Err(EngineError::internal("sync_x", "the sync stopped with no answer"))
            }
        }
    }

    /// `list_x_posts` (4.6).
    pub(crate) async fn list_x_posts(&self, list: pb::ListXPosts) -> Result<pb::XPosts, EngineError> {
        let (posts, more) =
            self.store(|s| s.list_x_posts_filtered(list.before_seq, &list.folder_id, &list.category, list.unread, X_POST_LIST_BYTES))?;
        self.x_posts_answer(posts, more).await
    }

    /// `mark_x_post` (CONTRACTS-18.md 11.3): the post as it is now, with the
    /// counts of the host.
    pub(crate) async fn mark_x_post(&self, mark: pb::MarkXPost) -> Result<pb::XPosts, EngineError> {
        use pb::mark_x_post::Mark;
        let post_id = mark.post_id;
        let found = match mark.mark {
            None => return Err(EngineError::new(pb::ErrorCode::InvalidArgument, "Say what to mark.")),
            Some(Mark::Read(read)) => {
                let now = now_ms() as i64;
                self.store(|s| s.mark_x_post_read(&post_id, read, now))?
            }
            Some(Mark::Category(category)) => {
                let category = category.trim();
                if category.chars().any(char::is_control) {
                    return Err(EngineError::new(pb::ErrorCode::InvalidArgument, "A category is one line of text."));
                }
                if category.len() > X_CATEGORY_MAX_BYTES {
                    return Err(EngineError::new(pb::ErrorCode::InvalidArgument, "This category is too long."));
                }
                self.store(|s| s.set_x_post_category(&post_id, category))?
            }
        };
        let post = match found {
            true => self.store(|s| s.x_post(&post_id))?,
            false => None,
        };
        let post = post.ok_or_else(|| EngineError::new(pb::ErrorCode::NotFound, "This post is not on this Mac."))?;
        self.x_posts_answer(vec![post], false).await
    }

    /// An answer `x_posts` of `posts`, with the folders, the categories and
    /// the counts of the host, and its account (4.6, 11.2).
    async fn x_posts_answer(&self, posts: Vec<pb::XPost>, more: bool) -> Result<pb::XPosts, EngineError> {
        Ok(pb::XPosts {
            posts,
            folders: self.store(|s| s.x_folders())?,
            more,
            account: Some(self.x_account().await?),
            categories: self.store(|s| s.x_categories())?,
            unread: self.store(|s| s.x_unread_count())?,
        })
    }

    /// `read_x_media` (4.5).
    pub(crate) async fn read_x_media(&self, read: pb::ReadXMedia) -> Result<pb::XMediaChunk, EngineError> {
        self.x_media_chunk(read).await
    }

    /// Called by the Vault (E1803) when the Client ID of X changes or is
    /// removed: signs X out, as `sign_out_x` does, and forgets a sign-in
    /// begun with the old Client ID (CONTRACTS-18.md 2.2).
    pub(crate) async fn sign_out_for_vault(&self) {
        lock(&self.x_state().pending).take();
        if let Err(error) = self.x_remove_file().await {
            tracing::error!(%error, "X could not be signed out after a change of its Client ID");
        }
    }

    /// Starts the folders (when `folders`) and the media (4.4, 4.5) after a
    /// sync, in the background, one pass at a time on a host. A sync that
    /// ends during a pass gets one more pass after it.
    fn x_background(&self, folders: bool) {
        let (engine, state) = (self.clone(), self.x_state());
        if folders {
            state.folders.store(true, Ordering::SeqCst);
        }
        state.again.store(true, Ordering::SeqCst);
        tokio::spawn(async move {
            loop {
                let Ok(one) = state.background.try_lock() else { return };
                while state.again.swap(false, Ordering::SeqCst) {
                    if state.folders.swap(false, Ordering::SeqCst)
                        && let Err(error) = engine.sync_x_folders().await
                    {
                        tracing::warn!(%error, "the bookmark folders of X were not read");
                    }
                    if let Err(error) = engine.download_x_media().await {
                        tracing::warn!(%error, "the media of the posts of X were not downloaded");
                    }
                }
                drop(one);
                // A sync that ended between the last look and the unlock.
                if !state.again.load(Ordering::SeqCst) {
                    return;
                }
            }
        });
    }
}

/// The callback that the owner registers in his X app (3.1).
fn redirect_uri() -> String {
    format!("http://127.0.0.1:{X_LOGIN_PORT}/x/callback")
}

/// 32 bytes of the OS's random source in base64url with no padding: 43
/// characters of the unreserved set (3.2 step 2), a PKCE verifier or a `state`.
fn random_text() -> Result<String, EngineError> {
    let mut bytes = [0u8; 32];
    SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| EngineError::internal("the random source", "it gave no bytes"))?;
    Ok(base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes))
}

/// The worlds of the acceptance tests, for the test below.
#[cfg(test)]
#[allow(clippy::duplicate_mod)]
#[path = "../tests/common/mod.rs"]
mod common;

#[cfg(test)]
mod tests {
    use super::common::engine_world::EngineWorld;
    use super::*;

    /// The Vault (E1803) calls this when the Client ID changes: X is signed
    /// out, and a sign-in begun with the old Client ID cannot finish.
    #[tokio::test(flavor = "multi_thread")]
    async fn e1801_a_change_of_the_client_id_signs_x_out() {
        let w = EngineWorld::new("exit 0").await;
        let state = w.engine.paths().state();
        let vault = r#"{"keys":[{"key_id":"x_client_id","name":"X","value":"test-client-id","set_ms":1}]}"#;
        std::fs::write(state.join("vault.json"), vault).expect("vault.json");
        std::fs::write(state.join("x.json"), r#"{"user_id":"42","access_token":"a","refresh_token":"r"}"#).expect("x.json");
        assert!(w.engine.read_x_account().await.expect("the account").signed_in);
        let login = w
            .engine
            .begin_x_login(pb::BeginXLogin {
                redirect_port: u32::from(X_LOGIN_PORT),
            })
            .await
            .expect("begun");
        let pending = login
            .authorize_url
            .split('&')
            .find_map(|pair| pair.strip_prefix("state="))
            .expect("a state")
            .to_string();

        w.engine.sign_out_for_vault().await;
        assert!(!state.join("x.json").exists());
        assert!(!w.engine.read_x_account().await.expect("the account").signed_in);
        let finish = w
            .engine
            .finish_x_login(pb::FinishXLogin {
                code: "test-code".into(),
                state: pending,
            })
            .await
            .expect_err("forgotten");
        assert_eq!((finish.code, finish.message.as_str()), (ErrorCode::FailedPrecondition, TOO_OLD));
        // Signed out already: nothing changes.
        w.engine.sign_out_for_vault().await;
    }
}
