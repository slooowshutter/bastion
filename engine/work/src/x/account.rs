//! `state/x.json` (CONTRACTS-18.md 3.3): the account, its tokens and the
//! last sync, written as `vault.json` is (a new file of mode 0600, a
//! rename, an fsync of the folder), and where an unfinished sync goes on
//! (4.1). Every change goes through the file lock of the engine, the
//! refresh of the token included.

use std::future::Future;
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use bastion_core::{EngineError, Secret};
use bastion_protocol::pb;
use serde_json::{Value, json};
use tokio::time::Instant;

use super::Setup;
use super::api::{self, Failure, SIGN_IN_AGAIN, UNREACHABLE};
use crate::engine::{Engine, now_ms};

/// The token is refreshed when it ends sooner than this (3.3).
const REFRESH_BEFORE_MS: i64 = 60_000;

/// What `x.json` holds.
pub(super) struct XFile {
    pub user_id: String,
    pub username: String,
    pub name: String,
    pub profile_image_url: String,
    pub verified: bool,
    /// Empty once X refused the tokens: "Sign in to X again.".
    pub access_token: Secret,
    pub refresh_token: Secret,
    pub expires_ms: i64,
    pub last_sync_ms: i64,
    pub last_sync_new: u32,
    pub last_sync_reads: u32,
    pub problem: String,
    /// A sync that stopped before its end: the next one goes on from there.
    pub resume: Option<Walk>,
    /// The first sync stopped at a place X refused: it reads again from the
    /// newest, passing the posts it has, and gives the older ones the `seq`
    /// from this one down.
    pub first_restart: Option<i64>,
}

/// A walk through the bookmarks, newest first (4.1).
pub(super) struct Walk {
    /// Where the next read starts. `None`: at the newest.
    pub token: Option<String>,
    /// The `seq` of the next new post; each new post takes one less.
    pub seq: i64,
    /// The first sync: pages of `X_FIRST_PAGE`, and a known post is passed,
    /// not a stop.
    pub first: bool,
}

impl XFile {
    pub(super) fn signed_in(&self) -> bool {
        !self.access_token.is_empty()
    }

    fn of(value: &Value) -> XFile {
        let text = |name: &str| value[name].as_str().unwrap_or_default().to_string();
        let number = |name: &str| value[name].as_i64().unwrap_or(0);
        let count = |name: &str| u32::try_from(number(name)).unwrap_or(0);
        let resume = value["resume_token"].as_str().filter(|token| !token.is_empty()).map(|token| Walk {
            token: Some(token.to_string()),
            seq: number("resume_seq"),
            first: value["resume_first"].as_bool().unwrap_or(false),
        });
        XFile {
            user_id: text("user_id"),
            username: text("username"),
            name: text("name"),
            profile_image_url: text("profile_image_url"),
            verified: value["verified"].as_bool().unwrap_or(false),
            access_token: Secret::new(text("access_token")),
            refresh_token: Secret::new(text("refresh_token")),
            expires_ms: number("expires_ms"),
            last_sync_ms: number("last_sync_ms"),
            last_sync_new: count("last_sync_new"),
            last_sync_reads: count("last_sync_reads"),
            problem: text("problem"),
            resume,
            first_restart: value["first_restart_seq"].as_i64(),
        }
    }

    fn to_json(&self) -> Value {
        let resume = self.resume.as_ref();
        json!({
            "user_id": self.user_id,
            "username": self.username,
            "name": self.name,
            "profile_image_url": self.profile_image_url,
            "verified": self.verified,
            "access_token": self.access_token.expose(),
            "refresh_token": self.refresh_token.expose(),
            "expires_ms": self.expires_ms,
            "last_sync_ms": self.last_sync_ms,
            "last_sync_new": self.last_sync_new,
            "last_sync_reads": self.last_sync_reads,
            "problem": self.problem,
            "resume_token": resume.and_then(|walk| walk.token.clone()).unwrap_or_default(),
            "resume_seq": resume.map_or(0, |walk| walk.seq),
            "resume_first": resume.is_some_and(|walk| walk.first),
            "first_restart_seq": self.first_restart,
        })
    }
}

/// Runs a step that touches the disk off the async threads.
async fn blocking<T: Send + 'static>(what: &str, step: impl FnOnce() -> Result<T, EngineError> + Send + 'static) -> Result<T, EngineError> {
    tokio::task::spawn_blocking(step)
        .await
        .map_err(|error| EngineError::internal(what, error))?
}

/// `x.json`. None when there is none; a file that does not parse is moved
/// aside as `x.json.broken-<ms>` and counts as none. No error and no log
/// line holds a byte of it.
fn read_file(path: &Path) -> Result<Option<XFile>, EngineError> {
    let bytes = match std::fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(EngineError::internal(&format!("cannot read {}", path.display()), error)),
    };
    match serde_json::from_slice::<Value>(&bytes) {
        Ok(value) if value.is_object() => Ok(Some(XFile::of(&value))),
        _ => {
            let aside = path.with_file_name(format!("x.json.broken-{}", now_ms()));
            std::fs::rename(path, &aside)
                .map_err(|error| EngineError::internal(&format!("cannot move {} aside", path.display()), error))?;
            tracing::error!(path = %aside.display(), "x.json did not parse: it was moved aside, and X is signed out");
            Ok(None)
        }
    }
}

/// Writes `x.json` in `state`: a new file of mode 0600, synced, renamed
/// over it, then the folder synced. A step that fails is `INTERNAL` with
/// its cause, and the new file is removed.
fn write_file(state: &Path, file: &XFile) -> Result<(), EngineError> {
    static CALLS: AtomicU64 = AtomicU64::new(0);
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(state)
        .map_err(|error| EngineError::internal(&format!("cannot make {}", state.display()), error))?;
    let path = state.join("x.json");
    let new = state.join(format!(
        "x.json.{}-{}.new",
        std::process::id(),
        CALLS.fetch_add(1, Ordering::Relaxed)
    ));
    let written = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&new)
        .and_then(|mut out| {
            out.write_all(file.to_json().to_string().as_bytes())?;
            out.sync_all()
        })
        .and_then(|()| std::fs::rename(&new, &path));
    if let Err(error) = written {
        if let Err(removed) = std::fs::remove_file(&new)
            && removed.kind() != std::io::ErrorKind::NotFound
        {
            tracing::warn!(path = %new.display(), error = %removed, "cannot remove a new file of x.json");
        }
        return Err(EngineError::internal(&format!("cannot write {}", path.display()), error));
    }
    std::fs::File::open(state)
        .and_then(|folder| rustix::fs::fsync(&folder).map_err(std::io::Error::from))
        .map_err(|error| EngineError::internal(&format!("cannot sync {}", state.display()), error))
}

/// The text of a 429: the time that X gives, in the time zone of the host.
async fn wait_text(reset: Option<i64>) -> String {
    let Some(reset) = reset else {
        return "X asks to wait.".to_string();
    };
    let zone = tokio::fs::read("/etc/localtime").await.ok();
    let offset = zone
        .as_deref()
        .and_then(|zone| bastion_agent::claude::usage_text::utc_offset_seconds(zone, reset.saturating_mul(1_000)));
    let in_day = reset.saturating_add(i64::from(offset.unwrap_or(0))).rem_euclid(86_400);
    format!("X asks to wait until {:02}:{:02}.", in_day / 3_600, in_day / 60 % 60)
}

impl Engine {
    fn x_path(&self) -> PathBuf {
        self.paths().state().join("x.json")
    }

    pub(super) async fn x_file(&self) -> Result<Option<XFile>, EngineError> {
        let path = self.x_path();
        blocking("the read of x.json", move || read_file(&path)).await
    }

    /// Writes `file` as `x.json`. The caller holds the file lock.
    async fn x_write(&self, file: XFile) -> Result<(), EngineError> {
        let state = self.paths().state();
        blocking("the write of x.json", move || write_file(&state, &file)).await
    }

    /// Changes `x.json`; nothing when there is none (X was signed out meanwhile).
    pub(super) async fn x_update(&self, change: impl FnOnce(&mut XFile)) -> Result<(), EngineError> {
        let state = self.x_state();
        let _file = state.file.lock().await;
        let Some(mut file) = self.x_file().await? else {
            return Ok(());
        };
        change(&mut file);
        self.x_write(file).await
    }

    /// Removes `x.json` (3.3): the posts, folders and media stay.
    pub(super) async fn x_remove_file(&self) -> Result<(), EngineError> {
        let state = self.x_state();
        let _file = state.file.lock().await;
        let path = self.x_path();
        blocking("the removal of x.json", move || match std::fs::remove_file(&path) {
            Err(error) if error.kind() != std::io::ErrorKind::NotFound => {
                Err(EngineError::internal(&format!("cannot remove {}", path.display()), error))
            }
            _ => Ok(()),
        })
        .await
    }

    /// Stores the account of a sign-in (3.2 step 4). The same account keeps
    /// its last sync and where an unfinished sync goes on.
    pub(super) async fn x_signed_in(&self, user: api::User, tokens: api::Tokens) -> Result<(), EngineError> {
        let state = self.x_state();
        let _file = state.file.lock().await;
        let old = self.x_file().await?.filter(|old| old.user_id == user.user_id);
        let file = XFile {
            access_token: tokens.access_token,
            refresh_token: tokens.refresh_token.unwrap_or_else(|| Secret::new(String::new())),
            expires_ms: tokens.expires_ms,
            last_sync_ms: old.as_ref().map_or(0, |old| old.last_sync_ms),
            last_sync_new: old.as_ref().map_or(0, |old| old.last_sync_new),
            last_sync_reads: old.as_ref().map_or(0, |old| old.last_sync_reads),
            problem: String::new(),
            first_restart: old.as_ref().and_then(|old| old.first_restart),
            resume: old.and_then(|old| old.resume),
            user_id: user.user_id,
            username: user.username,
            name: user.name,
            profile_image_url: user.profile_image_url,
            verified: user.verified,
        };
        self.x_write(file).await
    }

    /// `read_x_account` (3.3).
    pub(super) async fn x_account(&self) -> Result<pb::XAccount, EngineError> {
        let file = self.x_file().await?;
        let account = pb::XAccount {
            client_id_set: self.x_client_id().await?.is_some(),
            post_count: self.store(|s| s.x_post_count())?,
            ..Default::default()
        };
        let Some(file) = file else { return Ok(account) };
        Ok(pb::XAccount {
            signed_in: file.signed_in(),
            user_id: file.user_id,
            username: file.username,
            name: file.name,
            profile_image_url: file.profile_image_url,
            verified: file.verified,
            last_sync_ms: file.last_sync_ms,
            last_sync_new: file.last_sync_new,
            last_sync_reads: file.last_sync_reads,
            problem: file.problem,
            ..account
        })
    }

    /// The account's ID and an access token that lasts at least
    /// `REFRESH_BEFORE_MS` more: refreshed when it does not, and the new
    /// tokens stored before anything else (3.3). A refresh that X refuses,
    /// or no way to refresh, is the failure of a 401.
    async fn x_access(&self, setup: &Setup) -> Result<(String, Secret), Failure> {
        let signed_out = || Failure::Status {
            status: 401,
            said: SIGN_IN_AGAIN.into(),
            reset: None,
        };
        let state = self.x_state();
        let _file = state.file.lock().await;
        let read = self.x_file().await.map_err(|error| {
            tracing::error!(%error, "x.json could not be read");
            signed_out()
        })?;
        let Some(mut file) = read.filter(XFile::signed_in) else {
            return Err(signed_out());
        };
        if file.expires_ms - now_ms() as i64 > REFRESH_BEFORE_MS {
            return Ok((file.user_id, file.access_token));
        }
        let client_id = self.x_client_id().await.ok().flatten();
        let refreshed = match client_id {
            Some(client_id) if !file.refresh_token.is_empty() => api::refresh(setup, &client_id, &file.refresh_token).await,
            _ => Err(signed_out()),
        };
        let tokens = match refreshed {
            Ok(tokens) => tokens,
            Err(Failure::Status {
                status: 400 | 401, said, ..
            }) => {
                tracing::warn!(said = %said, "X refused to refresh the token, or it cannot be refreshed");
                self.x_write(XFile {
                    access_token: Secret::new(String::new()),
                    refresh_token: Secret::new(String::new()),
                    problem: SIGN_IN_AGAIN.to_string(),
                    ..file
                })
                .await
                .unwrap_or_else(|error| tracing::error!(%error, "the tokens of X could not be removed"));
                return Err(signed_out());
            }
            Err(failure) => return Err(failure),
        };
        file.access_token = tokens.access_token;
        if let Some(refresh_token) = tokens.refresh_token {
            file.refresh_token = refresh_token;
        }
        file.expires_ms = tokens.expires_ms;
        let (user_id, access_token) = (file.user_id.clone(), file.access_token.clone());
        self.x_write(file).await.map_err(|error| {
            // X rotated the refresh token, and the new one is lost: a new sign-in is the way back.
            tracing::error!(%error, "the refreshed tokens of X could not be stored");
            signed_out()
        })?;
        Ok((user_id, access_token))
    }

    /// One read of X with a fresh token, within `deadline`. `Err(None)`: the
    /// time ran out. The refresh is not cut by the deadline: a rotated
    /// refresh token is always stored.
    pub(super) async fn x_read<Read>(
        &self,
        setup: &Setup,
        deadline: Instant,
        read: impl FnOnce(String, Secret) -> Read,
    ) -> Result<Value, Option<Failure>>
    where
        Read: Future<Output = Result<Value, Failure>>,
    {
        if Instant::now() >= deadline {
            return Err(None);
        }
        let (user_id, access_token) = self.x_access(setup).await.map_err(Some)?;
        let used = access_token.clone();
        match tokio::time::timeout_at(deadline, read(user_id, access_token)).await {
            Ok(Err(failure @ Failure::Status { status: 401, .. })) => {
                self.x_token_refused(&used).await;
                Err(Some(failure))
            }
            Ok(read) => read.map_err(Some),
            Err(_) => Err(None),
        }
    }

    /// X refused `used` with a 401 (3.3): the tokens are removed, unless a
    /// sign-in replaced them since the read began.
    async fn x_token_refused(&self, used: &Secret) {
        let removed = self
            .x_update(|file| {
                if file.access_token == *used {
                    file.access_token = Secret::new(String::new());
                    file.refresh_token = Secret::new(String::new());
                    file.problem = SIGN_IN_AGAIN.to_string();
                }
            })
            .await;
        if let Err(error) = removed {
            tracing::error!(%error, "the tokens of X could not be removed after X refused them");
        }
    }

    /// The problem of a read that failed (4.1 point 3). `x_read` removed the
    /// tokens of a 401 already.
    pub(super) async fn x_stop(&self, failure: Failure) -> String {
        match failure {
            Failure::Unreachable => UNREACHABLE.to_string(),
            Failure::Status { status: 401, .. } => SIGN_IN_AGAIN.to_string(),
            Failure::Status { status: 429, reset, .. } => wait_text(reset).await,
            Failure::Status { said, .. } => format!("X said: {said}"),
        }
    }
}
