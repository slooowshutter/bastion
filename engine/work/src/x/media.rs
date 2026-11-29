//! The photos and videos of the posts (CONTRACTS-18.md 4.5): downloaded in
//! the background after the folders, one file at a time, with `curl` run
//! as `apns.rs` runs it (no shell, the arguments as a list, an empty
//! environment), into `state/x-media/` (mode 0700, each file 0600); and
//! `read_x_media`, which gives them to the apps in chunks.

use std::io::SeekFrom;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};

use bastion_core::EngineError;
use bastion_core::limits::{X_MEDIA_CHUNK, X_MEDIA_MAX_BYTES};
use bastion_protocol::pb;
use bastion_store::x_posts::{XMediaFile, XMediaRow};
use tokio::io::{AsyncReadExt, AsyncSeekExt};
use tokio::process::Command;

use crate::engine::Engine;

const NOT_ON_HOST: &str = "This media is not on the host.";

/// The hosts of X's media; any other address is not downloaded.
const MEDIA_HOSTS: [&str; 2] = ["pbs.twimg.com", "video.twimg.com"];

/// `--max-time` of one download, in seconds (4.5).
const DOWNLOAD_MAX_SECS: &str = "600";

/// The exit status of `curl` for a file above `--max-filesize`.
const CURL_TOO_LARGE: i32 = 63;

/// What came of one medium.
enum Got {
    Stored(XMediaFile),
    TooLarge,
    /// An address that is not one to download.
    NotAllowed,
    /// A download that may work next time: its cause, for the log.
    Failed(String),
}

/// The extension of a file of X's media at `url`: only `https` on one of
/// `MEDIA_HOSTS`, and a path that ends in `.jpg` (or `.jpeg`), `.png` or
/// `.mp4`. `None`: not to download.
fn media_ext(url: &str) -> Option<&'static str> {
    let (host, path) = url.strip_prefix("https://")?.split_once('/')?;
    if !MEDIA_HOSTS.contains(&host) {
        return None;
    }
    let path = path.split(['?', '#']).next().unwrap_or_default();
    match path.rsplit_once('.')?.1.to_ascii_lowercase().as_str() {
        "jpg" | "jpeg" => Some("jpg"),
        "png" => Some("png"),
        "mp4" => Some("mp4"),
        _ => None,
    }
}

/// The type of a stored file, from its extension.
fn media_type(name: &str) -> &'static str {
    match name.rsplit_once('.').map(|(_, ext)| ext) {
        Some("png") => "image/png",
        Some("mp4") => "video/mp4",
        _ => "image/jpeg",
    }
}

/// The folder of the media in the state folder of the engine.
fn media_dir(state: &Path) -> PathBuf {
    state.join("x-media")
}

/// One medium (4.5): the file at its `url`, and a video's picture at
/// `preview_url` as `<media_key>-preview.jpg`. A picture that is not a
/// `.jpg` on X's hosts is left out: the video is kept without it.
async fn download(curl: &Path, dir: &Path, medium: &XMediaRow) -> Got {
    // The key names the files. X's keys are digits and `_`; with no `-` in a
    // key, no file of a key is the picture of another (`<key>-preview.jpg`).
    let key_ok = !medium.media_key.is_empty() && medium.media_key.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'_');
    let Some(ext) = media_ext(&medium.url).filter(|_| key_ok) else {
        return Got::NotAllowed;
    };
    let preview = media_ext(&medium.preview_url) == Some("jpg");
    if !preview && !medium.preview_url.is_empty() {
        tracing::warn!(media_key = %medium.media_key, "the picture of a video of X is not a .jpg of X: left out");
    }
    let file = format!("{}.{ext}", medium.media_key);
    let bytes = match fetch(curl, dir, &medium.url, &file).await {
        Ok(bytes) => bytes,
        Err(got) => return got,
    };
    let mut preview_file = String::new();
    if preview {
        preview_file = format!("{}-preview.jpg", medium.media_key);
        if let Err(got) = fetch(curl, dir, &medium.preview_url, &preview_file).await {
            return got;
        }
    }
    Got::Stored(XMediaFile { file, preview_file, bytes })
}

/// Downloads `url` to `dir/name`: into a new file of `dir`, which only the
/// engine's user may enter, then mode 0600 and a rename. Its size, or what
/// came instead.
async fn fetch(curl: &Path, dir: &Path, url: &str, name: &str) -> Result<u64, Got> {
    static CALLS: AtomicU64 = AtomicU64::new(0);
    let part = dir.join(format!(
        ".{name}.{}-{}.part",
        std::process::id(),
        CALLS.fetch_add(1, Ordering::Relaxed)
    ));
    let host = url.split('/').nth(2).unwrap_or_default();
    let max_filesize = X_MEDIA_MAX_BYTES.to_string();
    // `-q` first: no config file of the user is read. X's media addresses do
    // not redirect, and `[` or `{` in one is a character, not a pattern.
    let ran = Command::new(curl)
        .env_clear()
        .args(["-q", "--fail", "--silent", "--show-error", "--globoff", "--proto", "=https"])
        .args(["--max-filesize", &max_filesize, "--max-time", DOWNLOAD_MAX_SECS, "-o"])
        .arg(&part)
        .arg(url)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .output()
        .await;
    let got = match ran {
        Err(error) => Err(Got::Failed(format!("curl did not start for {host}: {error}"))),
        Ok(out) if out.status.code() == Some(CURL_TOO_LARGE) => Err(Got::TooLarge),
        Ok(out) if !out.status.success() => Err(Got::Failed(format!(
            "curl ended with {} for {host}: {}",
            out.status,
            String::from_utf8_lossy(&out.stderr).trim()
        ))),
        Ok(_) => keep(&part, &dir.join(name)).await,
    };
    if got.is_err()
        && let Err(error) = tokio::fs::remove_file(&part).await
        && error.kind() != std::io::ErrorKind::NotFound
    {
        tracing::warn!(path = %part.display(), %error, "a part of a medium of X could not be removed");
    }
    got
}

/// The downloaded `part` as `path`, mode 0600, and its size. Above
/// `X_MEDIA_MAX_BYTES` (a server that did not say its size): too large.
async fn keep(part: &Path, path: &Path) -> Result<u64, Got> {
    let failed = |what: &str, error: std::io::Error| Got::Failed(format!("{what} {}: {error}", path.display()));
    let bytes = tokio::fs::metadata(part)
        .await
        .map_err(|error| failed("cannot look at", error))?
        .len();
    if bytes > X_MEDIA_MAX_BYTES {
        return Err(Got::TooLarge);
    }
    tokio::fs::set_permissions(part, std::fs::Permissions::from_mode(0o600))
        .await
        .map_err(|error| failed("cannot set the mode of", error))?;
    tokio::fs::rename(part, path).await.map_err(|error| failed("cannot write", error))?;
    Ok(bytes)
}

impl Engine {
    /// Every medium that waits (4.5), one at a time, the newest posts first.
    pub(super) async fn download_x_media(&self) -> Result<(), EngineError> {
        let waiting = self.store(|s| s.waiting_x_media())?;
        if waiting.is_empty() {
            return Ok(());
        }
        let dir = media_dir(&self.paths().state());
        tokio::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&dir)
            .await
            .map_err(|error| EngineError::internal(&format!("cannot make {}", dir.display()), error))?;
        tokio::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700))
            .await
            .map_err(|error| EngineError::internal(&format!("cannot set the mode of {}", dir.display()), error))?;
        let curl = self.x_setup().curl;
        for medium in waiting {
            let (post_id, media_key) = (medium.post_id.as_str(), medium.media_key.as_str());
            match download(&curl, &dir, &medium).await {
                Got::Stored(file) => self.store(|s| s.x_media_stored(post_id, media_key, &file))?,
                Got::TooLarge => self.store(|s| s.x_media_too_large(post_id, media_key))?,
                Got::NotAllowed => {
                    tracing::warn!(media_key, "a medium of X has no address on the media hosts of X: not downloaded");
                    self.store(|s| s.x_media_failed(post_id, media_key))?;
                }
                Got::Failed(cause) => {
                    tracing::warn!(media_key, %cause, "a medium of X was not downloaded");
                    self.store(|s| s.x_media_try_failed(post_id, media_key))?;
                }
            }
        }
        Ok(())
    }

    /// `read_x_media` (4.5): up to `X_MEDIA_CHUNK` bytes from `offset`.
    pub(super) async fn x_media_chunk(&self, read: pb::ReadXMedia) -> Result<pb::XMediaChunk, EngineError> {
        let not_here = || EngineError::not_found(NOT_ON_HOST);
        let stored = self.store(|s| s.x_media_file(&read.media_key))?.ok_or_else(not_here)?;
        let name = if read.preview { stored.preview_file } else { stored.file };
        if name.is_empty() {
            return Err(not_here());
        }
        let path = media_dir(&self.paths().state()).join(&name);
        let cannot = |what: &str, error: std::io::Error| EngineError::internal(&format!("cannot {what} {}", path.display()), error);
        let mut file = match tokio::fs::File::open(&path).await {
            Ok(file) => file,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Err(not_here()),
            Err(error) => return Err(cannot("open", error)),
        };
        let total_bytes = file.metadata().await.map_err(|error| cannot("look at", error))?.len();
        if read.offset > total_bytes {
            return Err(EngineError::invalid(format!(
                "offset is above the size of the media, {total_bytes} bytes"
            )));
        }
        file.seek(SeekFrom::Start(read.offset))
            .await
            .map_err(|error| cannot("read", error))?;
        let length = (total_bytes - read.offset).min(X_MEDIA_CHUNK as u64) as usize;
        let mut data = vec![0u8; length];
        file.read_exact(&mut data).await.map_err(|error| cannot("read", error))?;
        Ok(pb::XMediaChunk {
            media_key: read.media_key,
            offset: read.offset,
            total_bytes,
            media_type: media_type(&name).to_string(),
            data,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e1801_only_x_media_addresses_are_downloaded() {
        assert_eq!(media_ext("https://pbs.twimg.com/media/GxYz.jpg"), Some("jpg"));
        assert_eq!(media_ext("https://pbs.twimg.com/media/GxYz.JPEG?name=large"), Some("jpg"));
        assert_eq!(media_ext("https://pbs.twimg.com/media/GxYz.png"), Some("png"));
        assert_eq!(
            media_ext("https://video.twimg.com/ext_tw_video/1/pu/vid/avc1/1280x720/a.mp4?tag=12"),
            Some("mp4")
        );
        for refused in [
            "http://pbs.twimg.com/media/a.jpg",
            "https://pbs.twimg.com.evil.example/media/a.jpg",
            "https://user@pbs.twimg.com/media/a.jpg",
            "https://pbs.twimg.com:8443/media/a.jpg",
            "https://evil.example/pbs.twimg.com/a.jpg",
            "https://video.twimg.com/a.m3u8",
            "https://pbs.twimg.com/media/a",
            "",
        ] {
            assert_eq!(media_ext(refused), None, "{refused}");
        }
        assert_eq!(media_type("3_1.jpg"), "image/jpeg");
        assert_eq!(media_type("3_1.png"), "image/png");
        assert_eq!(media_type("7_1.mp4"), "video/mp4");
        assert_eq!(media_type("7_1-preview.jpg"), "image/jpeg");
    }
}
