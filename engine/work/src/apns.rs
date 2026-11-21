//! Card E708. The sender to Apple (CONTRACTS-7.md 7.3): the token of Apple
//! (ES256), one run of `curl` for each push with its config on standard
//! input, and what the host does with each answer.
//!
//! No crate here speaks HTTP/2: `/usr/bin/curl --http2` does (D17). No
//! secret is ever in an argument of `curl`: the token of Apple and the URL
//! with the device token go on its standard input. The key of Apple is
//! never logged, never in an error text and never in a `Debug`; a log line
//! names a device by its ID and a token by its first 8 characters only.
//!
//! The key files are read by `push_key::read_key` (card E717), the one
//! reader of them: this card has none of its own, and needs E717 merged
//! first.

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use pitwall_core::limits::{APNS_TOKEN_REFRESH, PUSH_EXPIRY};
use pitwall_protocol::pb;
use pitwall_store::push::token_in_log;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWriteExt};
use tokio::process::Command;

use crate::push_key::{self, ApnsKey, KeyFileError};
use crate::push_rows::{Push, PushAnswer, PushError, PushSender};

/// The lead's decision for E708: the sender sends only for the topic of the
/// phone app. A row with another topic is refused with no call to Apple, so
/// a device can never make the host push to the bundle of another app.
const PHONE_TOPIC: &str = "com.marclamy.bastion";

/// The most of `curl`'s standard output that is kept: Apple's body and the
/// status line of `--write-out`. Apple answers nothing, or a short JSON
/// object (`{"reason":"…","timestamp":…}`, well under 100 bytes); 4 KiB is
/// far above that and still small. More is not an answer of Apple, and is
/// a failed connection.
const OUTPUT_MAX: usize = 4_096;

/// The reason in the answer of a push whose topic is not `PHONE_TOPIC`
/// (Apple's own word for a topic that the key may not use). Its status is 0:
/// Apple was not asked.
const TOPIC_REFUSED: &str = "TopicDisallowed";

/// The reason in the answer of a push with a control character in a value
/// of its config. Its status is 0: Apple was not asked.
const CONTROL_REFUSED: &str = "a value holds a control character";

/// The two addresses of Apple's service, with no path: the sender adds
/// `/3/device/<token>`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApnsUrls {
    /// For `PRODUCTION`.
    pub production: String,
    /// For `SANDBOX`.
    pub sandbox: String,
}

impl ApnsUrls {
    /// `https://api.push.apple.com` and `https://api.sandbox.push.apple.com`
    /// (7.3). A test gives `http://127.0.0.1:<port>` of the fake in their
    /// place.
    pub fn apple() -> ApnsUrls {
        ApnsUrls {
            production: "https://api.push.apple.com".into(),
            sandbox: "https://api.sandbox.push.apple.com".into(),
        }
    }
}

/// The clock of the sender: seconds since 1970. The engine reads the clock
/// of the system; a test gives one that it moves (the token of Apple lives
/// `APNS_TOKEN_REFRESH`, and `apns-expiration` counts from now).
pub type ApnsClock = Arc<dyn Fn() -> u64 + Send + Sync>;

/// The sender of the engine. One for the engine; `send` may run for several
/// pushes at the same time.
pub struct ApnsSender {
    _private: (),
    urls: ApnsUrls,
    key_dir: PathBuf,
    curl: PathBuf,
    timeout: Duration,
    clock: ApnsClock,
    /// Held for a few field operations and one signature, never across an
    /// `await`.
    state: Mutex<KeyState>,
    /// Held by `load_key` across its read and its store, so that a read of
    /// older files never replaces the key of a newer one.
    loading: Mutex<()>,
}

/// What the sender knows of the key of Apple. No `Debug`: it holds the key
/// and the token of Apple.
#[derive(Default)]
struct KeyState {
    /// One more at each `load_key`, so that the answer to a push of an
    /// older key never refuses, nor sets the token of, a newer one.
    generation: u64,
    key: Option<Arc<ApnsKey>>,
    token: Option<Bearer>,
    /// Apple's reason when it refused this key: no push runs until
    /// `load_key`.
    refused: Option<String>,
    /// The serial of the next token made.
    made: u64,
}

/// One token of Apple.
struct Bearer {
    text: String,
    /// Its `iat`.
    iat: u64,
    /// Which token it is, so that an expiry seen by two pushes at once makes
    /// one new token, not two (Apple refuses tokens made too often).
    serial: u64,
}

/// The token of Apple that one push uses, and the key it belongs to.
struct InUse {
    text: String,
    serial: u64,
    generation: u64,
}

/// What one answer of Apple is (7.3, "Answers").
#[derive(Debug, PartialEq, Eq)]
enum Verdict {
    Sent,
    Gone,
    Expired,
    KeyRefused(String),
    Refused(u16, String),
}

/// Maps a status and a reason to its verdict.
fn verdict(status: u16, reason: String) -> Verdict {
    match (status, reason.as_str()) {
        (200, _) => Verdict::Sent,
        (410, _) | (400, "BadDeviceToken") => Verdict::Gone,
        (403, "ExpiredProviderToken") => Verdict::Expired,
        (403, _) => Verdict::KeyRefused(reason),
        _ => Verdict::Refused(status, reason),
    }
}

/// True when a token of Apple made at `iat` must be made again at `now`: it
/// is `APNS_TOKEN_REFRESH` old, or its time is in the future (the clock went
/// back, and Apple may refuse a token from the future).
fn is_old(iat: u64, now: u64) -> bool {
    now < iat || now - iat >= APNS_TOKEN_REFRESH.as_secs()
}

/// True when no value holds a control character. Each value goes into the
/// config of curl between quotes; a line end, a NUL or any other control
/// character could end the value or the header, so such a push is refused
/// rather than escaped.
fn control_free(values: &[&str]) -> bool {
    values.iter().all(|value| !value.chars().any(char::is_control))
}

/// The host (and port) of a base URL, for a log line and an error text.
fn host_of(base: &str) -> &str {
    let rest = base.split_once("://").map_or(base, |(_, rest)| rest);
    rest.split('/').next().unwrap_or(rest)
}

/// The system clock in seconds since 1970 (0 before 1970, which no Mac is).
fn system_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|since| since.as_secs())
        .unwrap_or(0)
}

impl ApnsSender {
    /// A sender that posts to `urls` with the program `curl` (the engine
    /// gives `/usr/bin/curl`), with `--max-time` of `timeout` in whole
    /// seconds (the engine gives `APNS_TIMEOUT`), and reads the key of Apple
    /// from `key_dir` (the state folder: `push_key::KEY_FILE` and
    /// `push_key::IDS_FILE`, through `push_key::read_key`). It reads nothing
    /// yet: until `load_key`, it has no key. Its clock is the clock of the
    /// system.
    pub fn new(urls: ApnsUrls, key_dir: PathBuf, curl: PathBuf, timeout: Duration) -> ApnsSender {
        ApnsSender {
            _private: (),
            urls,
            key_dir,
            curl,
            timeout,
            clock: Arc::new(system_now),
            state: Mutex::new(KeyState::default()),
            loading: Mutex::new(()),
        }
    }

    /// The same sender with `clock` in place of the clock of the system.
    pub fn with_clock(self, clock: ApnsClock) -> ApnsSender {
        ApnsSender { clock, ..self }
    }

    /// Reads the two files of 7.5 again (at the start, and after each
    /// `set_push_key`) with `push_key::read_key(key_dir)`. `Ok(Some(key))`:
    /// push is on with that key. It forgets the token of Apple that it made
    /// and a refusal of the key (`PushError::KeyRefused`): a new key is tried
    /// again. `Ok(None)` or an `Err`: push is off, with one `info` line whose
    /// message is "Push is off: no key of Apple."; the `Err` (whose text
    /// never holds the key, `push_key::KeyFileError`) goes on that line as a
    /// field. Blocking: it reads files.
    pub fn load_key(&self) {
        self.load_key_with(push_key::read_key);
    }

    /// `load_key` with `read` in place of `push_key::read_key` (a test
    /// stops between the read and the store).
    fn load_key_with(&self, read: impl FnOnce(&Path) -> Result<Option<ApnsKey>, KeyFileError>) {
        // The reads and the stores of two calls never interleave: the last
        // read is the one that stays.
        let _loading = self.loading.lock().unwrap_or_else(PoisonError::into_inner);
        let key = match read(&self.key_dir) {
            Ok(Some(key)) => Some(Arc::new(key)),
            Ok(None) => {
                tracing::info!("Push is off: no key of Apple.");
                None
            }
            Err(error) => {
                tracing::info!(%error, "Push is off: no key of Apple.");
                None
            }
        };
        let mut state = self.state();
        state.generation += 1;
        state.key = key;
        state.token = None;
        state.refused = None;
    }

    fn state(&self) -> MutexGuard<'_, KeyState> {
        // Nothing here panics while it holds the lock but `ring`; the fields
        // stay whole either way.
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// The token of Apple for a push: the one made last, or a new one when
    /// none was made, the last is old, or `expired` is the serial of the last
    /// (Apple said it expired). `Err` when there is no key or it was refused.
    fn bearer(&self, expired: Option<u64>) -> Result<InUse, PushError> {
        let now = (self.clock)();
        let mut state = self.state();
        if let Some(reason) = &state.refused {
            return Err(PushError::KeyRefused { reason: reason.clone() });
        }
        let Some(key) = state.key.clone() else {
            return Err(PushError::NoKey);
        };
        let stale = match &state.token {
            None => true,
            Some(token) => is_old(token.iat, now) || expired == Some(token.serial),
        };
        if stale {
            let text = provider_token(&key, now)?;
            state.made += 1;
            let serial = state.made;
            state.token = Some(Bearer { text, iat: now, serial });
        }
        let generation = state.generation;
        match &state.token {
            Some(token) => Ok(InUse {
                text: token.text.clone(),
                serial: token.serial,
                generation,
            }),
            None => Err(PushError::NoKey),
        }
    }

    /// Apple refused the key of `generation`: no push runs until `load_key`.
    /// The `warn` line is written once, by the push that refuses it first.
    fn refuse(&self, generation: u64, push: &Push, reason: &str) {
        let mut state = self.state();
        if state.generation != generation || state.refused.is_some() {
            return;
        }
        state.refused = Some(reason.to_string());
        state.token = None;
        drop(state);
        tracing::warn!(
            device_id = %push.device_id,
            token = %token_in_log(&push.token),
            "Apple refused the push key: {}",
            reason.escape_debug()
        );
    }

    /// One run of `curl` for `push` with the token `bearer`: Apple's status
    /// and reason, or the cause of a failed connection.
    async fn post(&self, base: &str, bearer: &str, push: &Push) -> Result<(u16, String), String> {
        let host = host_of(base);
        let expiration = (self.clock)().saturating_add(PUSH_EXPIRY.as_secs());
        let config = curl_config(base, bearer, push, expiration);
        let stdout = self.run_curl(base.starts_with("https://"), config, host).await?;
        read_answer(&stdout).ok_or_else(|| format!("the output of curl for {host} is not an answer"))
    }

    /// Runs `curl` with `config` on its standard input, and returns its
    /// standard output. Standard error is not kept: only the status of exit
    /// and the host make the cause, never a text of the program that might
    /// hold the path (the device token) or a header.
    ///
    /// The environment of curl is empty: no variable of the engine reaches
    /// it, so no proxy (`https_proxy`, `ALL_PROXY`), no other certificate
    /// store (`CURL_CA_BUNDLE`, `SSL_CERT_FILE`) and no config folder
    /// (`CURL_HOME`). With `-q` first (`curl_args`), no config file of the
    /// user is read either. A push goes straight to Apple or not at all.
    async fn run_curl(&self, https: bool, config: String, host: &str) -> Result<Vec<u8>, String> {
        let mut child = Command::new(&self.curl)
            .env_clear()
            .args(curl_args(https, self.timeout))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .map_err(|error| format!("curl did not start for {host}: {error}"))?;
        let (Some(mut stdin), Some(stdout)) = (child.stdin.take(), child.stdout.take()) else {
            return Err(format!("curl for {host} has no pipes"));
        };
        let run = async {
            let write = async move {
                let written = stdin.write_all(config.as_bytes()).await;
                drop(stdin);
                written
            };
            let (written, read) = tokio::join!(write, read_bounded(stdout, OUTPUT_MAX));
            (written, read, child.wait().await)
        };
        let ended = tokio::time::timeout(self.timeout, run).await;
        let Ok((written, read, status)) = ended else {
            if let Err(error) = child.kill().await {
                tracing::debug!(%error, "curl could not be stopped after its time");
            }
            return Err(format!("no answer from {host} within {} seconds", self.timeout.as_secs()));
        };
        let status = status.map_err(|error| format!("curl for {host} could not be waited for: {error}"))?;
        if !status.success() {
            return Err(match status.code() {
                Some(code) => format!("curl ended with ({code}) for {host}"),
                None => format!("curl was stopped by a signal for {host}"),
            });
        }
        written.map_err(|error| format!("the config could not be given to curl for {host}: {error}"))?;
        let (stdout, whole) = read.map_err(|error| format!("the output of curl for {host} could not be read: {error}"))?;
        if !whole {
            return Err(format!("the output of curl for {host} is longer than {OUTPUT_MAX} bytes"));
        }
        Ok(stdout)
    }

    /// Steps 2 to 4 of `send`, after the checks of step 1.
    async fn send_checked(&self, base: &str, push: &Push) -> Result<PushAnswer, PushError> {
        let mut in_use = self.bearer(None)?;
        let mut retried = false;
        loop {
            let answer = self.post(base, &in_use.text, push).await;
            let (status, reason) = match answer {
                Ok(answer) => answer,
                Err(cause) => {
                    tracing::warn!(
                        device_id = %push.device_id,
                        token = %token_in_log(&push.token),
                        %cause,
                        "the push did not reach Apple"
                    );
                    return Err(PushError::Connection(cause));
                }
            };
            match verdict(status, reason) {
                Verdict::Sent => return Ok(PushAnswer::Sent),
                Verdict::Gone => return Ok(PushAnswer::Gone),
                Verdict::Expired if !retried => {
                    tracing::debug!(device_id = %push.device_id, "the token of Apple expired: it is made again");
                    retried = true;
                    in_use = self.bearer(Some(in_use.serial))?;
                }
                Verdict::Expired => {
                    let reason = "ExpiredProviderToken".to_string();
                    self.refuse(in_use.generation, push, &reason);
                    return Err(PushError::KeyRefused { reason });
                }
                Verdict::KeyRefused(reason) => {
                    self.refuse(in_use.generation, push, &reason);
                    return Err(PushError::KeyRefused { reason });
                }
                Verdict::Refused(status, reason) => {
                    tracing::warn!(
                        device_id = %push.device_id,
                        token = %token_in_log(&push.token),
                        status,
                        "Apple refused the push: {}",
                        reason.escape_debug()
                    );
                    return Err(PushError::Refused { status, reason });
                }
            }
        }
    }
}

impl PushSender for ApnsSender {
    /// Sends one push (7.3):
    ///
    /// 1. No key: `Err(NoKey)`, and no process. The key refused before:
    ///    `Err(KeyRefused)` with Apple's reason of then, and no process.
    /// 2. The token of Apple: the one made last, or a new one
    ///    (`provider_token` at the time of the clock) when none was made or
    ///    the last is `APNS_TOKEN_REFRESH` old or older.
    /// 3. One run of `curl` with `curl_args` and, on its standard input,
    ///    `curl_config` of the URL of the push's environment, the token, the
    ///    push and an expiration of the clock + `PUSH_EXPIRY`. `read_answer`
    ///    reads its standard output.
    /// 4. The answer: 200 `Ok(Sent)`. 410, or 400 with the reason
    ///    `BadDeviceToken`: `Ok(Gone)`. 403 with `ExpiredProviderToken`: a
    ///    new token of Apple, and the push is sent once more; that second
    ///    answer counts, but a second 403 of any reason is a refusal. Any
    ///    other 403: the key is refused, `Err(KeyRefused)`, one `warn` line
    ///    "Apple refused the push key: <reason>", and no later push runs a
    ///    process until `load_key`. Any other answer: `Err(Refused)` with one
    ///    `warn` line. A process that does not start, a status of exit that
    ///    is not 0, an output that does not read, or no end within the time
    ///    of `new` (the process is killed): `Err(Connection)` with one `warn`
    ///    line. No retry but the one above.
    ///
    /// The text of `Connection`, and the `warn` line, hold for a status of
    /// exit that is not 0 only that status as `(<n>)` (the number in
    /// brackets of the program, for example `(7)`) and the host of the URL,
    /// never the rest of standard error. The program names the host and the
    /// port there today ("(7) Failed to connect to 127.0.0.1 port 1 …",
    /// "(6) Could not resolve host: <host>"), but nothing promises that it
    /// never writes the path (the device token) or a header.
    async fn send(&self, push: Push) -> Result<PushAnswer, PushError> {
        {
            let state = self.state();
            if let Some(reason) = &state.refused {
                return Err(PushError::KeyRefused { reason: reason.clone() });
            }
            if state.key.is_none() {
                return Err(PushError::NoKey);
            }
        }
        let base = match push.environment {
            pb::PushEnvironment::Production => self.urls.production.clone(),
            pb::PushEnvironment::Sandbox => self.urls.sandbox.clone(),
            pb::PushEnvironment::Unspecified => {
                tracing::warn!(device_id = %push.device_id, "a push row has no environment: nothing was sent");
                return Err(PushError::Refused {
                    status: 0,
                    reason: "no environment".into(),
                });
            }
        };
        if push.topic != PHONE_TOPIC {
            tracing::warn!(
                device_id = %push.device_id,
                topic = %push.topic.escape_debug(),
                "a push row has a topic that is not the phone app's: nothing was sent"
            );
            return Err(PushError::Refused {
                status: 0,
                reason: TOPIC_REFUSED.into(),
            });
        }
        if !control_free(&[&base, &push.token, &push.topic, &push.collapse_id, &push.payload]) {
            tracing::warn!(
                device_id = %push.device_id,
                "a push holds a control character in a value for curl: nothing was sent"
            );
            return Err(PushError::Refused {
                status: 0,
                reason: CONTROL_REFUSED.into(),
            });
        }
        self.send_checked(&base, &push).await
    }
}

/// The token of Apple (7.3): `<header>.<claims>.<signature>`, each in
/// base64url with no padding. The header is the bytes
/// `{"alg":"ES256","kid":"<key.key_id()>"}`, the claims the bytes
/// `{"iss":"<key.team_id()>","iat":<iat_secs>}`, and the signature the 64
/// bytes of `key.sign` over `<header>.<claims>`. A failure of `sign`:
/// `Err(NoKey)`.
pub fn provider_token(key: &ApnsKey, iat_secs: u64) -> Result<String, PushError> {
    // The IDs are 10 characters of `A-Z 0-9` (`read_key`): nothing to escape.
    let header = URL_SAFE_NO_PAD.encode(format!(r#"{{"alg":"ES256","kid":"{}"}}"#, key.key_id()));
    let claims = URL_SAFE_NO_PAD.encode(format!(r#"{{"iss":"{}","iat":{iat_secs}}}"#, key.team_id()));
    let signed = format!("{header}.{claims}");
    let signature = key.sign(signed.as_bytes()).map_err(|error| {
        tracing::warn!(%error, "the token of Apple could not be made");
        PushError::NoKey
    })?;
    Ok(format!("{signed}.{}", URL_SAFE_NO_PAD.encode(signature)))
}

/// The arguments of `curl` (7.3), in this order: `-q` (it must be the
/// first: curl then reads no config file of the user, such as `~/.curlrc`,
/// whose lines would apply to every push), `--silent`, `--show-error`,
/// `--config`, `-`, `--max-time`, the whole seconds of `timeout`,
/// `--write-out`, `\n%{http_code}` (a backslash and an `n`, which curl
/// writes as a line end), and last `--http2` when `https` (the URL is an
/// `https` one). Nothing else: no URL, no header, no token.
pub fn curl_args(https: bool, timeout: Duration) -> Vec<String> {
    let mut args: Vec<String> = ["-q", "--silent", "--show-error", "--config", "-", "--max-time"]
        .map(String::from)
        .to_vec();
    args.push(timeout.as_secs().to_string());
    args.push("--write-out".into());
    args.push("\\n%{http_code}".into());
    if https {
        args.push("--http2".into());
    }
    args
}

/// A value of the curl config between its quotes: a backslash before each
/// `"` and `\`, and nothing else. No escape that curl would turn back into a
/// control character is ever written: `send` refuses a value with one.
fn quoted(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for c in value.chars() {
        if c == '"' || c == '\\' {
            out.push('\\');
        }
        out.push(c);
    }
    out.push('"');
    out
}

/// The config of `curl` on its standard input (7.3): one line for each
/// option, each ending with a line end, in this order:
///
/// ```text
/// url = "<base>/3/device/<token>"
/// header = "authorization: bearer <bearer>"
/// header = "apns-topic: <topic>"
/// header = "apns-push-type: alert"
/// header = "apns-priority: 10"
/// header = "apns-expiration: <expiration_secs>"
/// header = "apns-collapse-id: <collapse_id>"
/// data-raw = "<payload>"
/// ```
///
/// Each value is quoted with curl's rule: a backslash before each `"` and
/// each `\`. No value holds a line end: the token is hex and the topic
/// `A-Z a-z 0-9 . -` (checked by `register_push`), the collapse ID is an ID
/// and a kind, and the payload is compact JSON. `send` refuses a push with a
/// control character in any value before it calls this.
pub fn curl_config(base: &str, bearer: &str, push: &Push, expiration_secs: u64) -> String {
    let lines = [
        ("url", format!("{base}/3/device/{}", push.token)),
        ("header", format!("authorization: bearer {bearer}")),
        ("header", format!("apns-topic: {}", push.topic)),
        ("header", "apns-push-type: alert".to_string()),
        ("header", "apns-priority: 10".to_string()),
        ("header", format!("apns-expiration: {expiration_secs}")),
        ("header", format!("apns-collapse-id: {}", push.collapse_id)),
        ("data-raw", push.payload.clone()),
    ];
    let mut config = String::new();
    for (option, value) in lines {
        config.push_str(option);
        config.push_str(" = ");
        config.push_str(&quoted(&value));
        config.push('\n');
    }
    config
}

/// Reads the standard output of one run of `curl` (7.3): the text after the
/// last line end is the status (3 digits), the text before it is Apple's
/// body. Returns the status and the `reason` of the body (a JSON object;
/// empty when the body is empty, not JSON, or has no `reason`). `None` when
/// there is no line end or the status is not a number.
pub fn read_answer(stdout: &[u8]) -> Option<(u16, String)> {
    let end = stdout.iter().rposition(|&b| b == b'\n')?;
    let (body, status) = (&stdout[..end], &stdout[end + 1..]);
    if status.len() != 3 || !status.iter().all(u8::is_ascii_digit) {
        return None;
    }
    let status: u16 = std::str::from_utf8(status).ok()?.parse().ok()?;
    let reason = serde_json::from_slice::<serde_json::Value>(body)
        .ok()
        .and_then(|value| value.get("reason")?.as_str().map(str::to_string))
        .unwrap_or_default();
    Some((status, reason))
}

/// Reads `reader` to its end, keeping at most `max` bytes, so a program
/// that writes without end never fills the memory and never blocks on a
/// full pipe. The flag is false when there was more than `max`.
async fn read_bounded<R: AsyncRead + Unpin>(mut reader: R, max: usize) -> std::io::Result<(Vec<u8>, bool)> {
    let mut kept = Vec::new();
    let mut whole = true;
    let mut chunk = [0u8; 4096];
    loop {
        let n = reader.read(&mut chunk).await?;
        if n == 0 {
            return Ok((kept, whole));
        }
        let room = max - kept.len();
        if n > room {
            whole = false;
        }
        kept.extend_from_slice(&chunk[..n.min(room)]);
    }
}

/// What the tests of this crate need of Apple: a key in the two files of
/// 7.5, and a plain HTTP/1.1 server on the loopback that answers each push
/// (the form of `tests/support/fake_apns.rs`).
#[cfg(test)]
pub(crate) mod test_apple {
    use std::os::unix::fs::PermissionsExt;
    use std::path::Path;
    use std::sync::{Arc, Mutex};

    use base64::Engine as _;
    use base64::engine::general_purpose::STANDARD;
    use ring::rand::SystemRandom;
    use ring::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
    use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
    use tokio::net::TcpListener;

    use crate::push_key;

    /// A new key of Apple in `dir`, as `set_push_key` writes it.
    pub(crate) fn write_key(dir: &Path) {
        let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new()).expect("a key");
        let pem = format!(
            "-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n",
            STANDARD.encode(der.as_ref())
        );
        std::fs::create_dir_all(dir).expect("the folder");
        std::fs::write(dir.join(push_key::KEY_FILE), pem).expect("key");
        std::fs::write(dir.join(push_key::IDS_FILE), r#"{"key_id":"ABCDE12345","team_id":"TEAM123456"}"#).expect("ids");
        for name in [push_key::KEY_FILE, push_key::IDS_FILE] {
            std::fs::set_permissions(dir.join(name), std::fs::Permissions::from_mode(0o600)).expect("mode");
        }
    }

    /// The server: every request gets `status` and `body`; it keeps the path
    /// of each. It stops when dropped.
    pub(crate) struct Apple {
        pub(crate) origin: String,
        paths: Arc<Mutex<Vec<String>>>,
        task: tokio::task::JoinHandle<()>,
    }

    impl Drop for Apple {
        fn drop(&mut self) {
            self.task.abort();
        }
    }

    impl Apple {
        pub(crate) async fn start(status: u16, body: &'static str) -> Apple {
            let listener = TcpListener::bind("127.0.0.1:0").await.expect("a test port");
            let origin = format!("http://{}", listener.local_addr().expect("its address"));
            let paths = Arc::new(Mutex::new(Vec::new()));
            let seen = paths.clone();
            let task = tokio::spawn(async move {
                while let Ok((stream, _)) = listener.accept().await {
                    let seen = seen.clone();
                    tokio::spawn(async move {
                        let mut reader = BufReader::new(stream);
                        let mut line = String::new();
                        if reader.read_line(&mut line).await.unwrap_or(0) == 0 {
                            return;
                        }
                        let path = line.split_whitespace().nth(1).unwrap_or_default().to_string();
                        let mut length = 0usize;
                        loop {
                            let mut header = String::new();
                            if reader.read_line(&mut header).await.unwrap_or(0) == 0 {
                                return;
                            }
                            let header = header.trim_end();
                            if header.is_empty() {
                                break;
                            }
                            if let Some((name, value)) = header.split_once(':')
                                && name.eq_ignore_ascii_case("content-length")
                            {
                                length = value.trim().parse().unwrap_or(0);
                            }
                        }
                        let mut body_in = vec![0u8; length];
                        if reader.read_exact(&mut body_in).await.is_err() {
                            return;
                        }
                        seen.lock().expect("lock").push(path);
                        let reply = format!(
                            "HTTP/1.1 {status} X\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                            body.len()
                        );
                        let mut stream = reader.into_inner();
                        let _ = stream.write_all(reply.as_bytes()).await;
                        let _ = stream.shutdown().await;
                    });
                }
            });
            Apple { origin, paths, task }
        }

        pub(crate) fn paths(&self) -> Vec<String> {
            self.paths.lock().expect("lock").clone()
        }
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;
    use std::path::Path;
    use std::time::Instant;

    use super::test_apple::{Apple, write_key};
    use super::*;

    fn push(topic: &str, environment: pb::PushEnvironment) -> Push {
        Push {
            device_id: "d".into(),
            token: "ab".repeat(32),
            environment,
            topic: topic.into(),
            collapse_id: "c:finished".into(),
            payload: "{}".into(),
        }
    }

    fn urls(base: &str) -> ApnsUrls {
        ApnsUrls {
            production: base.into(),
            sandbox: base.into(),
        }
    }

    /// A sender with a key whose `curl` does not exist: any run of it would
    /// be a `Connection` error.
    fn keyed_sender(dir: &Path) -> ApnsSender {
        write_key(dir);
        let urls = ApnsUrls {
            production: "http://p.test".into(),
            sandbox: "http://s.test".into(),
        };
        let sender = ApnsSender::new(urls, dir.to_path_buf(), dir.join("no-curl"), Duration::from_secs(1));
        sender.load_key();
        sender
    }

    /// A stand-in for curl: a script that numbers its runs (`run.<n>`, made
    /// with `mkdir`, so two runs at once never share a number), keeps its
    /// process ID, its environment and its standard input, waits for `go`
    /// when `hold.<n>` is there, never ends when `forever` is there, and
    /// prints `reply.<n>`, else `reply`, else an empty body and 200. Every
    /// program by its full path: its environment is empty. `--probe` only
    /// ends (see `new`).
    struct StandIn {
        dir: tempfile::TempDir,
    }

    impl StandIn {
        fn new() -> StandIn {
            let dir = tempfile::Builder::new().prefix("pw708u").tempdir_in("/tmp").expect("temp dir");
            let d = dir.path().display();
            let script = format!(
                r#"#!/bin/sh
if [ "$1" = "--probe" ]; then exit 0; fi
d='{d}'
n=1
while ! /bin/mkdir "$d/run.$n" 2>/dev/null; do n=$((n + 1)); done
echo $$ > "$d/pid.$n"
/usr/bin/env > "$d/env.$n"
/bin/cat > "$d/stdin.$n"
if [ -f "$d/hold.$n" ]; then while [ ! -f "$d/go" ]; do /bin/sleep 0.02; done; fi
if [ -f "$d/forever" ]; then exec /bin/sleep 30; fi
if [ -f "$d/reply.$n" ]; then /bin/cat "$d/reply.$n"; elif [ -f "$d/reply" ]; then /bin/cat "$d/reply"; else printf '\n200'; fi
"#
            );
            let path = dir.path().join("curl");
            std::fs::write(&path, script).expect("the script");
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("mode");
            // Another test of this process may fork while the script is open
            // for writing; until that child runs its own program, running the
            // script fails with "Text file busy". Wait for the end of that.
            for _ in 0..500 {
                if std::process::Command::new(&path).arg("--probe").status().is_ok() {
                    return StandIn { dir };
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            panic!("the stand-in for curl never runs")
        }

        fn file(&self, name: &str) -> std::path::PathBuf {
            self.dir.path().join(name)
        }

        fn put(&self, name: &str, text: &str) {
            std::fs::write(self.file(name), text).expect("a file of the stand-in");
        }

        fn runs(&self) -> usize {
            (1..).take_while(|n| self.file(&format!("run.{n}")).exists()).count()
        }

        fn bearer(&self, n: usize) -> String {
            let config = std::fs::read_to_string(self.file(&format!("stdin.{n}"))).expect("the config");
            config
                .lines()
                .find_map(|line| line.strip_prefix(r#"header = "authorization: bearer "#))
                .and_then(|rest| rest.strip_suffix('"'))
                .expect("a token of Apple")
                .to_string()
        }

        /// A sender with this stand-in, a key, and `timeout`.
        fn sender(&self, timeout: Duration) -> ApnsSender {
            let keys = self.file("state");
            write_key(&keys);
            let sender = ApnsSender::new(urls("http://apple.test"), keys, self.file("curl"), timeout);
            sender.load_key();
            sender
        }

        async fn wait_for(&self, name: &str) {
            for _ in 0..500 {
                if self.file(name).exists() {
                    return;
                }
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
            panic!("{name} never came");
        }
    }

    #[tokio::test]
    async fn e708_other_topic_refused_with_no_call() {
        let dir = tempfile::tempdir().expect("dir");
        let sender = keyed_sender(dir.path());
        let answer = sender.send(push("com.other.app", pb::PushEnvironment::Production)).await;
        assert_eq!(
            answer,
            Err(PushError::Refused {
                status: 0,
                reason: TOPIC_REFUSED.into()
            })
        );
        // The phone's topic goes on to run `curl` (here: one that is not there).
        let answer = sender.send(push(PHONE_TOPIC, pb::PushEnvironment::Production)).await;
        assert!(matches!(answer, Err(PushError::Connection(_))), "{answer:?}");
    }

    #[tokio::test]
    async fn e708_no_environment_refused_with_no_call() {
        let dir = tempfile::tempdir().expect("dir");
        let sender = keyed_sender(dir.path());
        let answer = sender.send(push(PHONE_TOPIC, pb::PushEnvironment::Unspecified)).await;
        assert!(matches!(answer, Err(PushError::Refused { status: 0, .. })), "{answer:?}");
    }

    #[tokio::test]
    async fn e708_curl_that_does_not_start_is_a_connection_error() {
        let dir = tempfile::tempdir().expect("dir");
        let sender = keyed_sender(dir.path());
        match sender.send(push(PHONE_TOPIC, pb::PushEnvironment::Sandbox)).await {
            Err(PushError::Connection(cause)) => assert!(cause.contains("s.test") && !cause.contains(&"ab".repeat(32)), "{cause}"),
            other => panic!("{other:?}"),
        }
    }

    /// Point 6 of the second round: a token from the future is made again.
    #[test]
    fn e708_refresh_at_its_limit() {
        let refresh = APNS_TOKEN_REFRESH.as_secs();
        assert!(!is_old(100, 100));
        assert!(!is_old(100, 100 + refresh - 1));
        assert!(is_old(100, 100 + refresh));
        assert!(is_old(100, 100 + refresh + 1));
        // The clock went back: the token's time is in the future.
        assert!(is_old(100, 99));
    }

    #[test]
    fn e708_verdicts() {
        assert_eq!(verdict(200, "x".into()), Verdict::Sent);
        assert_eq!(verdict(410, String::new()), Verdict::Gone);
        assert_eq!(verdict(400, "BadDeviceToken".into()), Verdict::Gone);
        assert_eq!(verdict(400, "BadTopic".into()), Verdict::Refused(400, "BadTopic".into()));
        assert_eq!(verdict(403, "ExpiredProviderToken".into()), Verdict::Expired);
        assert_eq!(verdict(403, String::new()), Verdict::KeyRefused(String::new()));
        assert_eq!(verdict(0, String::new()), Verdict::Refused(0, String::new()));
    }

    #[tokio::test]
    async fn e708_output_bound_at_its_limit() {
        let at = vec![b'x'; OUTPUT_MAX];
        assert_eq!(read_bounded(&at[..], OUTPUT_MAX).await.expect("read"), (at.clone(), true));
        let past = vec![b'x'; OUTPUT_MAX + 1];
        let (kept, whole) = read_bounded(&past[..], OUTPUT_MAX).await.expect("read");
        assert_eq!((kept.len(), whole), (OUTPUT_MAX, false));
    }

    /// Point 8 (d): the bound through `send`: an output of `OUTPUT_MAX`
    /// bytes is an answer, one more byte is a failed connection.
    #[tokio::test]
    async fn e708_output_past_its_bound_through_send() {
        let curl = StandIn::new();
        let sender = curl.sender(Duration::from_secs(5));
        let one = push(PHONE_TOPIC, pb::PushEnvironment::Production);
        curl.put("reply", &format!("{}\n200", "x".repeat(OUTPUT_MAX - 4)));
        assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Sent));
        // Past the bound, the first `OUTPUT_MAX` bytes alone would read as a
        // 200: they must not.
        curl.put("reply", &format!("{}\n200\n200", "x".repeat(OUTPUT_MAX - 4)));
        assert!(matches!(sender.send(one).await, Err(PushError::Connection(_))));
    }

    /// Point 3: a control character in any value is refused before any
    /// process runs, and the quoting never writes an escape of one.
    #[tokio::test]
    async fn e708_control_character_refused_with_no_call() {
        let curl = StandIn::new();
        let sender = curl.sender(Duration::from_secs(5));
        let refused = Err(PushError::Refused {
            status: 0,
            reason: CONTROL_REFUSED.into(),
        });
        let base = push(PHONE_TOPIC, pb::PushEnvironment::Production);
        let mut odd = Vec::new();
        for bad in ["\n", "\r", "\0", "\u{1b}", "\u{7f}", "\u{85}"] {
            let mut one = base.clone();
            one.collapse_id = format!("c{bad}x-injected: 1");
            odd.push(one);
            let mut one = base.clone();
            one.payload = format!("{{\"a\":\"{bad}\"}}");
            odd.push(one);
            let mut one = base.clone();
            one.token = format!("ab{bad}");
            odd.push(one);
        }
        for one in odd {
            assert_eq!(sender.send(one).await, refused);
        }
        assert_eq!(curl.runs(), 0, "no process for a value with a control character");
        assert_eq!(quoted("a\"b\\c"), "\"a\\\"b\\\\c\"");
    }

    /// Point 2: curl gets an empty environment.
    #[tokio::test]
    async fn e708_curl_gets_no_variable_of_the_engine() {
        assert!(std::env::var_os("HOME").is_some() && std::env::var_os("PATH").is_some());
        let curl = StandIn::new();
        let sender = curl.sender(Duration::from_secs(5));
        assert_eq!(
            sender.send(push(PHONE_TOPIC, pb::PushEnvironment::Production)).await,
            Ok(PushAnswer::Sent)
        );
        let env = std::fs::read_to_string(curl.file("env.1")).expect("the environment");
        assert!(
            !env.lines().any(|line| line.starts_with("HOME=") || line.starts_with("PATH=")),
            "{env}"
        );
    }

    /// Point 8 (a): a curl that never ends is killed at the time limit.
    #[tokio::test]
    async fn e708_curl_that_never_ends_is_killed() {
        let curl = StandIn::new();
        curl.put("forever", "");
        let sender = curl.sender(Duration::from_secs(1));
        let started = Instant::now();
        let answer = sender.send(push(PHONE_TOPIC, pb::PushEnvironment::Production)).await;
        assert!(matches!(answer, Err(PushError::Connection(_))), "{answer:?}");
        assert!(started.elapsed() < Duration::from_secs(5), "{:?}", started.elapsed());
        let pid = std::fs::read_to_string(curl.file("pid.1")).expect("its process ID");
        let alive = std::process::Command::new("/bin/kill")
            .args(["-0", pid.trim()])
            .stderr(Stdio::null())
            .status()
            .expect("kill runs");
        assert!(!alive.success(), "the process of curl is gone");
    }

    /// Point 8 (b): Apple refuses a push of the old key after `load_key`
    /// read a new one: the new key is not refused.
    #[tokio::test]
    async fn e708_answer_for_an_old_key_leaves_a_new_key_alone() {
        let curl = StandIn::new();
        let sender = curl.sender(Duration::from_secs(5));
        curl.put("hold.1", "");
        curl.put("reply.1", "{\"reason\":\"InvalidProviderToken\"}\n403");
        let one = push(PHONE_TOPIC, pb::PushEnvironment::Production);
        let (old, ()) = tokio::join!(sender.send(one.clone()), async {
            curl.wait_for("stdin.1").await;
            write_key(&curl.file("state"));
            sender.load_key();
            curl.put("go", "");
        });
        assert_eq!(
            old,
            Err(PushError::KeyRefused {
                reason: "InvalidProviderToken".into()
            })
        );
        assert_eq!(sender.send(one).await, Ok(PushAnswer::Sent));
        assert_eq!(curl.runs(), 2);
    }

    /// Point 8 (c): two pushes that both get `ExpiredProviderToken` make one
    /// new token, which both send again with.
    #[tokio::test]
    async fn e708_two_expired_at_once_make_one_token() {
        let curl = StandIn::new();
        let sender = curl.sender(Duration::from_secs(5));
        for n in [1, 2] {
            curl.put(&format!("hold.{n}"), "");
            curl.put(&format!("reply.{n}"), "{\"reason\":\"ExpiredProviderToken\"}\n403");
        }
        let one = push(PHONE_TOPIC, pb::PushEnvironment::Production);
        let (a, b, ()) = tokio::join!(sender.send(one.clone()), sender.send(one.clone()), async {
            curl.wait_for("stdin.1").await;
            curl.wait_for("stdin.2").await;
            curl.put("go", "");
        });
        assert_eq!((a, b), (Ok(PushAnswer::Sent), Ok(PushAnswer::Sent)));
        assert_eq!(curl.runs(), 4);
        assert_eq!(curl.bearer(1), curl.bearer(2));
        assert_ne!(curl.bearer(3), curl.bearer(1), "a new token");
        assert_eq!(curl.bearer(3), curl.bearer(4), "one new token, not two");
    }

    /// Point 4: a read of older files that ends after a read of newer ones
    /// never replaces the newer key.
    #[test]
    fn e708_an_older_read_never_replaces_a_newer_key() {
        let dir = tempfile::tempdir().expect("dir");
        let state = dir.path().join("state");
        std::fs::create_dir_all(&state).expect("state");
        let sender = Arc::new(ApnsSender::new(
            urls("http://apple.test"),
            state.clone(),
            dir.path().join("no-curl"),
            Duration::from_secs(1),
        ));
        let (read, was_read) = std::sync::mpsc::channel();
        let older = {
            let sender = sender.clone();
            std::thread::spawn(move || {
                sender.load_key_with(|state| {
                    let files = push_key::read_key(state);
                    let _ = read.send(());
                    // The newer `load_key` runs in this time.
                    std::thread::sleep(Duration::from_millis(300));
                    files
                })
            })
        };
        was_read.recv().expect("the older read");
        write_key(&state);
        let newer = {
            let sender = sender.clone();
            std::thread::spawn(move || sender.load_key())
        };
        older.join().expect("the older load");
        newer.join().expect("the newer load");
        assert!(sender.state().key.is_some(), "the key of the newer files stays");
    }

    #[test]
    fn e708_answer_status_is_three_digits() {
        assert_eq!(read_answer(b"\n000"), Some((0, String::new())));
        assert_eq!(read_answer(b"\n2000"), None);
        assert_eq!(read_answer(b"\n20"), None);
        assert_eq!(read_answer(b"{\"reason\":5}\n400"), Some((400, String::new())));
    }

    #[test]
    fn e708_host_of_a_base() {
        assert_eq!(host_of("https://api.push.apple.com"), "api.push.apple.com");
        assert_eq!(host_of("http://127.0.0.1:4000/x"), "127.0.0.1:4000");
        assert_eq!(host_of("apple.test"), "apple.test");
    }

    /// Point 1: with the arguments of `curl_args`, the real curl reads no
    /// `.curlrc` of the home folder that its environment names.
    #[tokio::test]
    async fn e708_curl_args_read_no_curlrc() {
        let apple = Apple::start(200, "").await;
        let home = tempfile::Builder::new().prefix("pw708q").tempdir_in("/tmp").expect("home");
        let trace = home.path().join("trace");
        std::fs::write(home.path().join(".curlrc"), format!("trace-ascii = \"{}\"\n", trace.display())).expect("the .curlrc");
        let mut child = Command::new("/usr/bin/curl")
            .env_clear()
            .env("HOME", home.path())
            .env("CURL_HOME", home.path())
            .args(curl_args(false, Duration::from_secs(5)))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .expect("curl runs");
        let mut stdin = child.stdin.take().expect("its standard input");
        stdin
            .write_all(format!("url = \"{}/3/device/ab\"\n", apple.origin).as_bytes())
            .await
            .expect("the config");
        drop(stdin);
        let output = child.wait_with_output().await.expect("curl ends");
        assert_eq!(read_answer(&output.stdout), Some((200, String::new())));
        assert_eq!(apple.paths().len(), 1);
        assert!(!trace.exists(), "curl read the .curlrc");
    }

    /// The real curl to a loopback Apple: the push reaches it directly and
    /// its answer reads as Apple's. Run as it is, and in a process of its own
    /// by `e708_curl_ignores_the_curlrc_and_proxy_of_the_user`.
    #[tokio::test]
    async fn e708_curl_reaches_apple_directly() {
        let apple = Apple::start(400, r#"{"reason":"BadDeviceToken"}"#).await;
        let dir = tempfile::tempdir().expect("dir");
        write_key(dir.path());
        let sender = ApnsSender::new(
            urls(&apple.origin),
            dir.path().to_path_buf(),
            PathBuf::from("/usr/bin/curl"),
            Duration::from_secs(5),
        );
        sender.load_key();
        let one = push(PHONE_TOPIC, pb::PushEnvironment::Production);
        assert_eq!(sender.send(one.clone()).await, Ok(PushAnswer::Gone));
        assert_eq!(apple.paths(), vec![format!("/3/device/{}", one.token)]);
    }

    /// Points 1, 2 and 8: with a hostile `~/.curlrc` (a proxy, a trace
    /// file, `fail`, `include`) and proxy and certificate variables in the
    /// engine's environment, the push still goes straight to Apple, and its
    /// answer still reads. This process runs `e708_curl_reaches_apple_directly`
    /// in a child with that home and those variables.
    #[test]
    fn e708_curl_ignores_the_curlrc_and_proxy_of_the_user() {
        let home = tempfile::Builder::new().prefix("pw708h").tempdir_in("/tmp").expect("home");
        let trace = home.path().join("trace");
        let curlrc = format!(
            "proxy = \"http://127.0.0.1:9\"\nfail\ninclude\ntrace-ascii = \"{}\"\n",
            trace.display()
        );
        std::fs::write(home.path().join(".curlrc"), curlrc).expect("the .curlrc");
        let proxy = "http://127.0.0.1:9";
        let output = std::process::Command::new(std::env::current_exe().expect("this test binary"))
            .args(["apns::tests::e708_curl_reaches_apple_directly", "--exact", "--test-threads=1"])
            .env("HOME", home.path())
            .env("CURL_HOME", home.path())
            .env("XDG_CONFIG_HOME", home.path())
            .env("http_proxy", proxy)
            .env("https_proxy", proxy)
            .env("HTTPS_PROXY", proxy)
            .env("ALL_PROXY", proxy)
            .env("all_proxy", proxy)
            .env("CURL_CA_BUNDLE", home.path().join("no-ca.pem"))
            .env("SSL_CERT_FILE", home.path().join("no-ca.pem"))
            .output()
            .expect("the child test runs");
        let text = String::from_utf8_lossy(&output.stdout);
        assert!(output.status.success() && text.contains("1 passed"), "{text}");
        assert!(!trace.exists(), "curl read the .curlrc of the user");
    }
}
