//! Card E407. The Streamable HTTP transport of an outside MCP server, the
//! reader of its event streams, and the small HTTPS client that OAuth uses
//! (CONTRACTS-4.md sections 6.1 (the URL rule) and 6.3).
//!
//! Each message is one `POST` to the URL of the server. TLS is `rustls` with
//! the roots of the system (`rustls-native-certs`), HTTP/1.1 only, no client
//! certificate. Redirects are never followed. An `http` URL is allowed only
//! for `127.0.0.1`, `[::1]` and `localhost`.
//!
//! **Errors hold no secret and no query** (6.3 rule 9): `HttpError` holds the
//! origin and the path of a URL, never its query, a header value or a body;
//! its `Display` and `Debug` follow the same rule. A login header value and a
//! token are `Secret`s.

use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

use pitwall_agent::mcp_client::{McpClientError, McpTransport};
use pitwall_core::{Secret, not_built};

/// Gives the access token of an OAuth login (card E408 implements it).
pub trait TokenSource: Send + Sync + 'static {
    /// The token to send now; refreshed first when it ends within `OAUTH_REFRESH_EARLY` (8.4).
    fn token(&self) -> Pin<Box<dyn Future<Output = Result<Secret, HttpError>> + Send + '_>>;
    /// The server answered 401 with `token`: refresh once (8.4).
    fn refused(&self, token: &Secret) -> Pin<Box<dyn Future<Output = Result<Secret, HttpError>> + Send + '_>>;
}

/// The login header of each request (6.3 rule 1).
#[derive(Clone)]
pub enum LoginHeader {
    None,
    /// `HEADER`: `<name>: <value>`.
    Header {
        name: String,
        value: Secret,
    },
    /// `OAUTH`: `Authorization: Bearer <token>`.
    Bearer(Arc<dyn TokenSource>),
}

/// The waits of the transport (6.3 rule 8). The engine passes
/// `MCP_CONNECT_WAIT` and `MCP_CALL_MAX`; a test passes short ones.
#[derive(Debug, Clone, Copy)]
pub struct HttpWaits {
    /// A connect and its TLS.
    pub connect: Duration,
    /// One answer.
    pub answer: Duration,
}

/// Each Display is the fixed text of section 18; `at` is the origin and path only.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum HttpError {
    #[error("The server could not be reached.")]
    Unreachable { at: String, cause: String },
    #[error("The certificate of the server is not valid.")]
    Certificate { at: String, cause: String },
    #[error("The server did not answer in time.")]
    Timeout { at: String },
    #[error("The server did not speak MCP.")]
    NotMcp { at: String, cause: String },
    #[error("The server refused the login.")]
    Refused { at: String },
    #[error("The server answered with a redirect.")]
    Redirect { at: String },
    #[error("The server did not speak MCP.")]
    TooLarge { at: String },
    #[error("Log in to use this server.")]
    NeedsLogin,
}

/// The `McpTransport` of a Streamable HTTP server (6.3). `send` returns when
/// the `POST` is started; the answer messages (a JSON body, or the events of
/// an SSE body up to the answer with the `id` of the request) come through
/// `recv`. It keeps `Mcp-Session-Id`, runs `initialize` again one time after
/// a `404` with a session, refreshes once after a `401` (`OAUTH`), answers a
/// request of the server inside a stream with a `POST`, and sends `DELETE`
/// with the session at its end.
pub struct HttpTransport {
    _private: (),
}

impl HttpTransport {
    /// Checks the URL (6.1: `https`, or `http` on loopback; no user part, no
    /// fragment) and loads the roots of the system. Makes no request.
    pub fn new(url: &str, login: LoginHeader, version: &str, waits: HttpWaits) -> Result<HttpTransport, HttpError> {
        let _ = (url, login, version, waits);
        not_built("E407")
    }
}

impl McpTransport for HttpTransport {
    #[allow(clippy::manual_async_fn)]
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
        async move {
            let _ = message;
            not_built("E407")
        }
    }

    #[allow(clippy::manual_async_fn)]
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
        async move { not_built("E407") }
    }
}

/// The answer of `request`.
pub struct HttpAnswer {
    pub status: u16,
    /// Names in lower case.
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

/// One HTTPS (or loopback HTTP) request, no redirect followed, a body of at most `max_bytes`. For OAuth (E408).
/// `allow_loopback_http`: an `http` URL on `127.0.0.1`, `[::1]` or `localhost` is allowed;
/// else only `https`. A `3xx` is an answer like any other (the caller decides).
pub async fn request(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<Vec<u8>>,
    max_bytes: usize,
    waits: HttpWaits,
    allow_loopback_http: bool,
) -> Result<HttpAnswer, HttpError> {
    let _ = (method, url, headers, body, max_bytes, waits, allow_loopback_http);
    not_built("E407")
}

/// Reads a `text/event-stream` body in pieces (6.3 rule 2): an event is its
/// `data:` lines joined with a line end; an event with an `event:` other than
/// `message` is skipped; `id:`, `retry:` and comment lines (`:`) are not used.
/// A line ends at `\n` or `\r\n`.
pub struct SseReader {
    _private: (),
}

impl SseReader {
    pub fn new() -> SseReader {
        not_built("E407")
    }

    /// The data of each event that these bytes complete.
    pub fn push(&mut self, bytes: &[u8]) -> Vec<String> {
        let _ = bytes;
        not_built("E407")
    }
}

impl Default for SseReader {
    fn default() -> SseReader {
        SseReader::new()
    }
}
