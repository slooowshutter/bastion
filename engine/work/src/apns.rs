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

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use pitwall_protocol::not_built;

use crate::push_key::ApnsKey;
use crate::push_rows::{Push, PushAnswer, PushError, PushSender};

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
        not_built("E708")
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
}

impl ApnsSender {
    /// A sender that posts to `urls` with the program `curl` (the engine
    /// gives `/usr/bin/curl`), with `--max-time` of `timeout` in whole
    /// seconds (the engine gives `APNS_TIMEOUT`), and reads the key of Apple
    /// from `key_dir` (the state folder: `push_key::KEY_FILE` and
    /// `push_key::IDS_FILE`, through `push_key::read_key`). It reads nothing
    /// yet: until `load_key`, it has no key. Its clock is the clock of the
    /// system.
    pub fn new(_urls: ApnsUrls, _key_dir: PathBuf, _curl: PathBuf, _timeout: Duration) -> ApnsSender {
        not_built("E708")
    }

    /// The same sender with `clock` in place of the clock of the system.
    pub fn with_clock(self, _clock: ApnsClock) -> ApnsSender {
        not_built("E708")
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
        not_built("E708")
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
    async fn send(&self, _push: Push) -> Result<PushAnswer, PushError> {
        not_built("E708")
    }
}

/// The token of Apple (7.3): `<header>.<claims>.<signature>`, each in
/// base64url with no padding. The header is the bytes
/// `{"alg":"ES256","kid":"<key.key_id()>"}`, the claims the bytes
/// `{"iss":"<key.team_id()>","iat":<iat_secs>}`, and the signature the 64
/// bytes of `key.sign` over `<header>.<claims>`. A failure of `sign`:
/// `Err(NoKey)`.
pub fn provider_token(_key: &ApnsKey, _iat_secs: u64) -> Result<String, PushError> {
    not_built("E708")
}

/// The arguments of `curl` (7.3), in this order: `--silent`,
/// `--show-error`, `--config`, `-`, `--max-time`, the whole seconds of
/// `timeout`, `--write-out`, `\n%{http_code}` (a backslash and an `n`, which
/// curl writes as a line end), and last `--http2` when `https` (the URL is
/// an `https` one). Nothing else: no URL, no header, no token.
pub fn curl_args(_https: bool, _timeout: Duration) -> Vec<String> {
    not_built("E708")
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
/// and a kind, and the payload is compact JSON.
pub fn curl_config(_base: &str, _bearer: &str, _push: &Push, _expiration_secs: u64) -> String {
    not_built("E708")
}

/// Reads the standard output of one run of `curl` (7.3): the text after the
/// last line end is the status (3 digits), the text before it is Apple's
/// body. Returns the status and the `reason` of the body (a JSON object;
/// empty when the body is empty, not JSON, or has no `reason`). `None` when
/// there is no line end or the status is not a number.
pub fn read_answer(_stdout: &[u8]) -> Option<(u16, String)> {
    not_built("E708")
}
