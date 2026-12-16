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
use std::io;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll};
use std::time::Duration;

use axum::http::request::Builder;
use bastion_agent::mcp_client::{McpClientError, McpTransport};
use bastion_core::Secret;
use bastion_core::limits::{MCP_HEADER_NAME_MAX, MCP_MESSAGE_MAX_BYTES, MCP_URL_MAX_BYTES, SECRET_MAX_BYTES, VAULT_KEYS_MAX};
use bytes::Bytes;
use http_body_util::{BodyExt, Full};
use hyper::Request;
use hyper::body::Incoming;
use hyper::header::{ACCEPT, CONTENT_TYPE, HOST, HeaderName, HeaderValue};
use hyper_util::rt::TokioIo;
use rustls::pki_types::ServerName;
use rustls::{ClientConfig, RootCertStore};
use serde_json::Value;
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};
use tokio::net::TcpStream;
use tokio::sync::{mpsc, watch};
use tokio_rustls::TlsConnector;

/// The session header of a streamable HTTP server (6.3 rule 3).
const SESSION_HEADER: &str = "mcp-session-id";
/// The protocol version header (6.3 rule 1).
const PROTOCOL_HEADER: &str = "mcp-protocol-version";
/// The `Accept` of every message (6.3 rule 1).
const ACCEPT_VALUE: &str = "application/json, text/event-stream";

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
/// the `POST` is started; the `POST` of a message waits until the `POST` of
/// every notification sent before it is answered (6.4 rule 1: `initialized`
/// comes before `tools/list`); the answer messages (a JSON body, or the events of
/// an SSE body up to the answer with the `id` of the request) come through
/// `recv`. It keeps `Mcp-Session-Id`, runs `initialize` again one time after
/// a `404` with a session, refreshes once after a `401` (`OAUTH`), answers a
/// request of the server inside a stream with a `POST`, and sends `DELETE`
/// with the session at its end.
pub struct HttpTransport {
    shared: Arc<Shared>,
    incoming: mpsc::UnboundedReceiver<Result<String, McpClientError>>,
    /// Becomes true when the last notification that `send` saw is done.
    notified: Option<watch::Receiver<bool>>,
    _private: (),
}

impl HttpTransport {
    /// Checks the URL (6.1: `https`, or `http` on loopback; no user part, no
    /// fragment) and loads the roots of the system. Makes no request.
    pub fn new(url: &str, login: LoginHeader, version: &str, waits: HttpWaits) -> Result<HttpTransport, HttpError> {
        Self::build(url, login, version, waits, None)
    }

    /// Ordered values of one static header. Only the first initialize can
    /// advance the list, before the server has accepted any message.
    pub fn with_header_keys(
        url: &str,
        name: &str,
        values: Vec<Secret>,
        version: &str,
        waits: HttpWaits,
    ) -> Result<HttpTransport, HttpError> {
        let invalid = || HttpError::Refused { at: sanitize(url) };
        if url.len() > MCP_URL_MAX_BYTES
            || name.len() > MCP_HEADER_NAME_MAX
            || HeaderName::from_bytes(name.as_bytes()).is_err()
            || matches!(
                name.to_ascii_lowercase().as_str(),
                "host" | "content-type" | "content-length" | "accept" | SESSION_HEADER | PROTOCOL_HEADER
            )
            || values.len() > VAULT_KEYS_MAX
            || values.iter().enumerate().any(|(i, value)| {
                let text = value.expose();
                text.is_empty()
                    || text.len() > SECRET_MAX_BYTES
                    || text.trim() != text
                    || text.chars().any(char::is_control)
                    || HeaderValue::from_bytes(text.as_bytes()).is_err()
                    || values[..i].contains(value)
            })
        {
            return Err(invalid());
        }
        let mut remaining = values.into_iter();
        let login = LoginHeader::Header {
            name: name.to_string(),
            value: remaining.next().ok_or_else(invalid)?,
        };
        let keys = HeaderKeys {
            first: true,
            replacement: None,
            calls: Vec::new(),
            remaining,
        };
        Self::build(url, login, version, waits, Some(Mutex::new(keys)))
    }

    fn build(
        url: &str,
        login: LoginHeader,
        version: &str,
        waits: HttpWaits,
        header_keys: Option<Mutex<HeaderKeys>>,
    ) -> Result<Self, HttpError> {
        let info = UrlInfo::parse(url, true)?;
        let tls = if info.https { Some(tls_config(&info.at)?) } else { None };
        let (outgoing, incoming) = mpsc::unbounded_channel();
        Ok(HttpTransport {
            shared: Arc::new(Shared {
                info,
                login,
                header_keys,
                version: version.to_string(),
                waits,
                tls,
                session: Mutex::new(None),
                init_message: Mutex::new(None),
                outgoing,
                handle: tokio::runtime::Handle::try_current().ok(),
            }),
            incoming,
            notified: None,
            _private: (),
        })
    }

    /// Register in send order, before the POST task can be delayed. Retire
    /// completed IDs on the next send, with no history of cancellations.
    fn track_tool(&self, message: &Value) -> Option<watch::Receiver<()>> {
        let mut keys = self.shared.keys()?;
        if message.get("jsonrpc")?.as_str()? != "2.0" {
            return None;
        }
        keys.calls.retain(|(_, call)| !call.is_closed());
        match message.get("method")?.as_str()? {
            "tools/call" => {
                let id = message.get("id").filter(|id| id.is_string() || id.is_number())?;
                let (call, active) = watch::channel(());
                keys.calls.push((id.clone(), call));
                Some(active)
            }
            "notifications/cancelled" if message.get("id").is_none() => {
                let cancelled = message.pointer("/params/requestId")?;
                keys.calls.retain(|(id, _)| id != cancelled);
                None
            }
            _ => None,
        }
    }
}

impl McpTransport for HttpTransport {
    #[allow(clippy::manual_async_fn)]
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send {
        let shared = self.shared.clone();
        let before = self.notified.clone();
        let parsed = serde_json::from_str::<Value>(&message).ok();
        let active = parsed.as_ref().and_then(|value| self.track_tool(value));
        let is_notification = parsed
            .as_ref()
            .is_some_and(|value| value.get("method").is_some() && value.get("id").is_none());
        // Claim the first message in send order, not the order in which the
        // spawned tasks run. A second send (including cancellation) pins it.
        let deadline = shared.keys().and_then(|mut keys| {
            if std::mem::take(&mut keys.first)
                && parsed.as_ref().is_some_and(|v| {
                    v.get("jsonrpc").and_then(Value::as_str) == Some("2.0")
                        && v.get("method").and_then(Value::as_str) == Some("initialize")
                        && v.get("id").is_some_and(|id| id.is_string() || id.is_number())
                        && v.get("result").is_none()
                        && v.get("error").is_none()
                })
            {
                Some(tokio::time::Instant::now() + shared.waits.connect)
            } else {
                keys.remaining = Default::default();
                None
            }
        });
        let done = if is_notification {
            let (done, notified) = watch::channel(false);
            self.notified = Some(notified);
            Some(done)
        } else {
            None
        };
        async move {
            tokio::spawn(async move {
                if let Some(mut before) = before
                    && before.wait_for(|done| *done).await.is_err()
                {
                    // The task of that notification ended without its answer: nothing to wait for.
                    tracing::debug!("a notification before this message ended early");
                }
                perform(shared, message, deadline, active).await;
                if let Some(done) = done {
                    done.send_replace(true);
                }
            });
            Ok(())
        }
    }

    #[allow(clippy::manual_async_fn)]
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send {
        async move {
            match self.incoming.recv().await {
                Some(Ok(text)) => Ok(Some(text)),
                Some(Err(error)) => Err(error),
                None => Ok(None),
            }
        }
    }
}

impl Drop for HttpTransport {
    fn drop(&mut self) {
        if let Some(mut keys) = self.shared.keys() {
            keys.calls.clear();
        }
        let Some(handle) = self.shared.handle.clone() else { return };
        if self.shared.session.lock().map(|session| session.is_none()).unwrap_or(true) {
            return;
        }
        let shared = self.shared.clone();
        handle.spawn(async move {
            delete(&shared).await;
        });
    }
}

struct HeaderKeys {
    first: bool,
    replacement: Option<Secret>,
    remaining: std::vec::IntoIter<Secret>,
    /// Dropping a sender withdraws permission to replay that tool call.
    calls: Vec<(Value, watch::Sender<()>)>,
}

/// The state that `send` and `recv` share.
struct Shared {
    info: UrlInfo,
    login: LoginHeader,
    header_keys: Option<Mutex<HeaderKeys>>,
    version: String,
    waits: HttpWaits,
    tls: Option<Arc<ClientConfig>>,
    session: Mutex<Option<String>>,
    /// The last `initialize` that `send` saw, repeated after a `404` (6.3 rule 3).
    init_message: Mutex<Option<String>>,
    outgoing: mpsc::UnboundedSender<Result<String, McpClientError>>,
    handle: Option<tokio::runtime::Handle>,
}

impl Shared {
    fn keys(&self) -> Option<std::sync::MutexGuard<'_, HeaderKeys>> {
        self.header_keys
            .as_ref()
            .map(|keys| keys.lock().unwrap_or_else(std::sync::PoisonError::into_inner))
    }

    fn header(&self, builder: Builder, name: &str, primary: &Secret) -> Builder {
        let keys = self.keys();
        let selected = keys.as_ref().and_then(|keys| keys.replacement.as_ref()).unwrap_or(primary);
        builder.header(name, selected.expose())
    }

    fn answer(&self, mut value: Value, text: String, forward: bool) -> Result<String, HttpError> {
        // The MCP client puts a server's error message into its own errors.
        // Preserve the JSON-RPC code but never forward echoed credentials.
        if self.header_keys.is_none() || value.get("method").is_some() {
            return Ok(text);
        }
        let text = if let Some(error) = value.get_mut("error") {
            let code = error.get("code").and_then(Value::as_i64).ok_or_else(|| HttpError::NotMcp {
                at: self.info.at.clone(),
                cause: "invalid JSON-RPC error".to_string(),
            })?;
            *error = serde_json::json!({"code": code, "message": "The server returned an error."});
            value.to_string()
        } else {
            text
        };
        // The reader routes by ID across all POSTs. A result or error on a
        // different stream also finishes the call before it can be replayed.
        if forward
            && let Some(id) = value.get("id")
            && let Some(mut keys) = self.keys()
        {
            keys.calls.retain(|(pending, _)| pending != id);
        }
        Ok(text)
    }
}

/// A checked URL (6.1) and the parts that a connection needs.
struct UrlInfo {
    /// The host with no brackets, for DNS and TLS.
    host: String,
    port: u16,
    /// `host[:port]`, the `Host` header.
    authority: String,
    /// The path and the query, the request target.
    path_query: String,
    https: bool,
    /// The origin and the path only, never the query (6.3 rule 9).
    at: String,
}

impl UrlInfo {
    fn parse(url: &str, allow_loopback_http: bool) -> Result<UrlInfo, HttpError> {
        let bad = || HttpError::Unreachable {
            at: sanitize(url),
            cause: "the URL is not valid".to_string(),
        };
        if url.contains('#') {
            return Err(bad());
        }
        let uri: hyper::Uri = url.parse().map_err(|_| bad())?;
        let scheme = uri.scheme_str().ok_or_else(bad)?;
        let authority = uri.authority().ok_or_else(bad)?;
        if authority.as_str().contains('@') {
            return Err(bad());
        }
        let host = authority.host().trim_matches(['[', ']']).to_string();
        let https = match scheme {
            "https" => true,
            "http" if allow_loopback_http && is_loopback(&host) => false,
            _ => return Err(bad()),
        };
        let port = uri.port_u16().unwrap_or(if https { 443 } else { 80 });
        let path_query = uri
            .path_and_query()
            .map(|part| part.as_str().to_string())
            .unwrap_or_else(|| "/".to_string());
        let at = format!("{scheme}://{authority}{}", uri.path());
        Ok(UrlInfo {
            host,
            port,
            authority: authority.as_str().to_string(),
            path_query,
            https,
            at,
        })
    }
}

fn is_loopback(host: &str) -> bool {
    host == "127.0.0.1" || host == "::1" || host == "localhost"
}

/// The origin and the path of a URL that may not parse, never its query.
fn sanitize(url: &str) -> String {
    let no_fragment = url.split('#').next().unwrap_or("");
    let no_query = no_fragment.split('?').next().unwrap_or("");
    match no_query.split_once("://") {
        Some((scheme, rest)) => {
            let rest = rest.split_once('@').map(|(_, tail)| tail).unwrap_or(rest);
            format!("{scheme}://{rest}")
        }
        None => no_query.to_string(),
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
    let info = UrlInfo::parse(url, allow_loopback_http)?;
    let at = info.at.clone();
    let tls = if info.https { Some(tls_config(&at)?) } else { None };
    let mut builder = Request::builder()
        .method(method)
        .uri(info.path_query.clone())
        .header(HOST, info.authority.clone());
    for (name, value) in headers {
        builder = builder.header(*name, *value);
    }
    let full = Full::new(Bytes::from(body.unwrap_or_default()));
    let request = builder.body(full).map_err(|error| HttpError::Unreachable {
        at: at.clone(),
        cause: error.to_string(),
    })?;
    let response = round_trip(&info, tls.as_ref(), waits, request).await?;
    let status = response.status().as_u16();
    let headers = response
        .headers()
        .iter()
        .map(|(name, value)| (name.as_str().to_string(), value.to_str().unwrap_or("").to_string()))
        .collect();
    let body = match tokio::time::timeout(waits.answer, read_limited(response.into_body(), max_bytes, &at)).await {
        Err(_) => return Err(HttpError::Timeout { at }),
        Ok(result) => result?,
    };
    Ok(HttpAnswer { status, headers, body })
}

/// An answer whose body is read as it comes (`request_streamed`).
pub struct StreamedAnswer {
    pub status: u16,
    body: Incoming,
    at: String,
}

impl StreamedAnswer {
    /// The next piece of the body; `None` at its end.
    pub async fn chunk(&mut self) -> Option<Result<Bytes, HttpError>> {
        loop {
            let frame = match self.body.frame().await? {
                Ok(frame) => frame,
                Err(error) => {
                    return Some(Err(HttpError::Unreachable {
                        at: self.at.clone(),
                        cause: error.to_string(),
                    }));
                }
            };
            if let Ok(data) = frame.into_data() {
                return Some(Ok(data));
            }
        }
    }

    /// The whole rest of the body, at most `max_bytes`, for an error text.
    pub async fn rest(self, max_bytes: usize) -> Result<Vec<u8>, HttpError> {
        read_limited(self.body, max_bytes, &self.at).await
    }
}

/// `request`, with the body read as it comes, for a body that streams (the
/// voice of the voice agent, CONTRACTS-23.md). `waits.answer` bounds the
/// wait for the status; the caller bounds the body.
pub async fn request_streamed(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<Vec<u8>>,
    waits: HttpWaits,
    allow_loopback_http: bool,
) -> Result<StreamedAnswer, HttpError> {
    let info = UrlInfo::parse(url, allow_loopback_http)?;
    let at = info.at.clone();
    let tls = if info.https { Some(tls_config(&at)?) } else { None };
    let mut builder = Request::builder()
        .method(method)
        .uri(info.path_query.clone())
        .header(HOST, info.authority.clone());
    for (name, value) in headers {
        builder = builder.header(*name, *value);
    }
    let full = Full::new(Bytes::from(body.unwrap_or_default()));
    let request = builder.body(full).map_err(|error| HttpError::Unreachable {
        at: at.clone(),
        cause: error.to_string(),
    })?;
    let response = round_trip(&info, tls.as_ref(), waits, request).await?;
    Ok(StreamedAnswer {
        status: response.status().as_u16(),
        body: response.into_body(),
        at,
    })
}

/// Reads a `text/event-stream` body in pieces (6.3 rule 2): an event is its
/// `data:` lines joined with a line end; an event with an `event:` other than
/// `message` is skipped; `id:`, `retry:` and comment lines (`:`) are not used.
/// A line ends at `\n` or `\r\n`.
pub struct SseReader {
    /// The bytes of the line that is not yet complete.
    buffer: Vec<u8>,
    /// The `data:` lines of the event that is being read.
    data: Vec<String>,
    /// The `event:` name of the event that is being read.
    event: Option<String>,
    /// True once the event that is being read, or its line, passed
    /// `MCP_MESSAGE_MAX_BYTES`: its bytes are not kept (6.3 rule 2).
    over: bool,
    invalid_utf8: bool,
    _private: (),
}

impl SseReader {
    pub fn new() -> SseReader {
        SseReader {
            buffer: Vec::new(),
            data: Vec::new(),
            event: None,
            over: false,
            invalid_utf8: false,
            _private: (),
        }
    }

    /// The data of each event that these bytes complete.
    pub fn push(&mut self, bytes: &[u8]) -> Vec<String> {
        self.buffer.extend_from_slice(bytes);
        let mut out = Vec::new();
        while let Some(index) = self.buffer.iter().position(|&byte| byte == b'\n') {
            let mut line: Vec<u8> = self.buffer.drain(..=index).collect();
            line.pop();
            if line.last() == Some(&b'\r') {
                line.pop();
            }
            // Only a complete line can be checked. UTF-8 may span frames.
            let line = String::from_utf8_lossy(&line);
            self.invalid_utf8 |= matches!(line, std::borrow::Cow::Owned(_));
            self.line(&line, &mut out);
        }
        if self.held() > MCP_MESSAGE_MAX_BYTES || self.event.as_ref().is_some_and(|name| name.len() > MCP_MESSAGE_MAX_BYTES) {
            self.over = true;
            self.buffer.clear();
            self.data.clear();
            self.event = None;
        }
        out
    }

    /// True once an event passed `MCP_MESSAGE_MAX_BYTES` before its end: the
    /// answer fails, and nothing of it is held.
    fn is_over(&self) -> bool {
        self.over
    }

    /// The length that the data of the event that is being read has at least,
    /// with the line that is not yet complete counted as a `data:` line.
    fn held(&self) -> usize {
        let mut line = self.buffer.as_slice();
        if let Some(rest) = line.strip_prefix(b"data:") {
            line = rest.strip_prefix(b" ").unwrap_or(rest);
        }
        if let Some(rest) = line.strip_suffix(b"\r") {
            line = rest;
        }
        let parts = self
            .data
            .iter()
            .map(String::len)
            .chain((!self.buffer.is_empty()).then_some(line.len()));
        let (count, bytes) = parts.fold((0usize, 0usize), |(count, bytes), len| (count + 1, bytes + len));
        bytes + count.saturating_sub(1)
    }

    /// One line of the stream: an empty line ends the event, every other line
    /// is a field (6.3 rule 2).
    fn line(&mut self, line: &str, out: &mut Vec<String>) {
        if line.is_empty() {
            if !self.data.is_empty() && self.event.as_deref().is_none_or(|name| name == "message") {
                out.push(self.data.join("\n"));
            }
            self.data.clear();
            self.event = None;
            return;
        }
        if line.starts_with(':') {
            return;
        }
        let (field, value) = match line.split_once(':') {
            Some((field, value)) => (field, value.strip_prefix(' ').unwrap_or(value)),
            None => (line, ""),
        };
        match field {
            "data" => self.data.push(value.to_string()),
            "event" => self.event = Some(value.to_string()),
            _ => {}
        }
    }
}

impl Default for SseReader {
    fn default() -> SseReader {
        SseReader::new()
    }
}

/// A connection to one HTTP or HTTPS server.
#[allow(clippy::large_enum_variant)]
pub(crate) enum Io {
    Plain(TcpStream),
    Tls(tokio_rustls::client::TlsStream<TcpStream>),
}

impl AsyncRead for Io {
    fn poll_read(self: Pin<&mut Self>, cx: &mut Context<'_>, buffer: &mut ReadBuf<'_>) -> Poll<io::Result<()>> {
        match self.get_mut() {
            Io::Plain(stream) => Pin::new(stream).poll_read(cx, buffer),
            Io::Tls(stream) => Pin::new(stream).poll_read(cx, buffer),
        }
    }
}

impl AsyncWrite for Io {
    fn poll_write(self: Pin<&mut Self>, cx: &mut Context<'_>, buffer: &[u8]) -> Poll<io::Result<usize>> {
        match self.get_mut() {
            Io::Plain(stream) => Pin::new(stream).poll_write(cx, buffer),
            Io::Tls(stream) => Pin::new(stream).poll_write(cx, buffer),
        }
    }

    fn poll_flush(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        match self.get_mut() {
            Io::Plain(stream) => Pin::new(stream).poll_flush(cx),
            Io::Tls(stream) => Pin::new(stream).poll_flush(cx),
        }
    }

    fn poll_shutdown(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        match self.get_mut() {
            Io::Plain(stream) => Pin::new(stream).poll_shutdown(cx),
            Io::Tls(stream) => Pin::new(stream).poll_shutdown(cx),
        }
    }
}

/// The roots of the system, parsed once for one URL (6.3 rule 6).
fn tls_config(at: &str) -> Result<Arc<ClientConfig>, HttpError> {
    let native = rustls_native_certs::load_native_certs();
    for error in &native.errors {
        tracing::warn!(%error, "a root of the system is not read and is skipped");
    }
    let mut roots = RootCertStore::empty();
    for certificate in native.certs {
        if let Err(error) = roots.add(certificate) {
            tracing::warn!(%error, "a root of the system does not parse and is skipped");
        }
    }
    if roots.is_empty() {
        return Err(HttpError::Certificate {
            at: at.to_string(),
            cause: "the system holds no trusted root".to_string(),
        });
    }
    let config = ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_safe_default_protocol_versions()
        .map_err(|error| HttpError::Certificate {
            at: at.to_string(),
            cause: error.to_string(),
        })?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Ok(Arc::new(config))
}

/// A certificate that the roots of the system do not trust is its own error
/// (section 18); every other TLS fault is a server that could not be reached.
fn tls_error(error: &io::Error, at: &str) -> HttpError {
    if let Some(rustls_error) = error.get_ref().and_then(|cause| cause.downcast_ref::<rustls::Error>())
        && matches!(rustls_error, rustls::Error::InvalidCertificate(_))
    {
        return HttpError::Certificate {
            at: at.to_string(),
            cause: rustls_error.to_string(),
        };
    }
    let mut source: Option<&(dyn std::error::Error + 'static)> = Some(error);
    while let Some(cause) = source {
        if let Some(rustls_error) = cause.downcast_ref::<rustls::Error>()
            && matches!(rustls_error, rustls::Error::InvalidCertificate(_))
        {
            return HttpError::Certificate {
                at: at.to_string(),
                cause: rustls_error.to_string(),
            };
        }
        source = cause.source();
    }
    HttpError::Unreachable {
        at: at.to_string(),
        cause: error.to_string(),
    }
}

/// TCP, and TLS for `https`, to the host of `url`, within `connect`: what
/// the socket of ElevenLabs runs on (`eleven.rs`, CONTRACTS-11.md 3.2 step
/// 4), with the URL rule and the TLS of every request here.
/// `allow_loopback_http` as in `request`.
pub(crate) async fn open_stream(url: &str, allow_loopback_http: bool, connect: Duration) -> Result<Io, HttpError> {
    let info = UrlInfo::parse(url, allow_loopback_http)?;
    let tls = if info.https { Some(tls_config(&info.at)?) } else { None };
    let waits = HttpWaits { connect, answer: connect };
    open(&info, tls.as_ref(), waits).await
}

/// TCP and TLS within the connect wait (6.3 rule 8).
async fn open(info: &UrlInfo, tls: Option<&Arc<ClientConfig>>, waits: HttpWaits) -> Result<Io, HttpError> {
    let at = info.at.clone();
    let host = info.host.clone();
    let port = info.port;
    let https = info.https;
    let config = tls.cloned();
    let connecting = async move {
        let tcp = TcpStream::connect((host.as_str(), port))
            .await
            .map_err(|error| HttpError::Unreachable {
                at: at.clone(),
                cause: error.to_string(),
            })?;
        if https {
            let config = config.ok_or_else(|| HttpError::Unreachable {
                at: at.clone(),
                cause: "the TLS setup is missing".to_string(),
            })?;
            let connector = TlsConnector::from(config);
            let name = ServerName::try_from(host.clone()).map_err(|_| HttpError::Unreachable {
                at: at.clone(),
                cause: "the host cannot be used for TLS".to_string(),
            })?;
            let stream = connector.connect(name, tcp).await.map_err(|error| tls_error(&error, &at))?;
            Ok(Io::Tls(stream))
        } else {
            Ok(Io::Plain(tcp))
        }
    };
    match tokio::time::timeout(waits.connect, connecting).await {
        Err(_) => Err(HttpError::Timeout { at: info.at.clone() }),
        Ok(result) => result,
    }
}

/// Opens one connection and starts one request; the answer head within the
/// answer wait (6.3 rule 8). The body is read by the caller.
async fn round_trip(
    info: &UrlInfo,
    tls: Option<&Arc<ClientConfig>>,
    waits: HttpWaits,
    request: Request<Full<Bytes>>,
) -> Result<hyper::Response<Incoming>, HttpError> {
    let at = info.at.clone();
    let io = open(info, tls, waits).await?;
    let (mut sender, connection) =
        hyper::client::conn::http1::handshake(TokioIo::new(io))
            .await
            .map_err(|error| HttpError::Unreachable {
                at: at.clone(),
                cause: error.to_string(),
            })?;
    tokio::spawn(async move {
        if let Err(error) = connection.await {
            tracing::debug!(%error, "an HTTP connection ended with an error");
        }
    });
    match tokio::time::timeout(waits.answer, sender.send_request(request)).await {
        Err(_) => Err(HttpError::Timeout { at }),
        Ok(Ok(response)) => Ok(response),
        Ok(Err(error)) => Err(HttpError::Unreachable {
            at,
            cause: error.to_string(),
        }),
    }
}

/// The whole body, at most `max_bytes` (above: `TooLarge`).
async fn read_limited(mut body: Incoming, max_bytes: usize, at: &str) -> Result<Vec<u8>, HttpError> {
    let mut out = Vec::new();
    while let Some(frame) = body.frame().await {
        let frame = frame.map_err(|error| HttpError::Unreachable {
            at: at.to_string(),
            cause: error.to_string(),
        })?;
        if let Some(data) = frame.data_ref() {
            if out.len() + data.len() > max_bytes {
                return Err(HttpError::TooLarge { at: at.to_string() });
            }
            out.extend_from_slice(data);
        }
    }
    Ok(out)
}

/// One step of the `send` of a message.
enum Step {
    /// The answer, when there is one.
    Done(Option<String>),
    /// `401` and the login is `OAUTH`: refresh once and try again.
    Unauthorized,
    /// `404` and a session is set: `initialize` again once and try again.
    SessionLost,
    /// `401` and the login is not `OAUTH`.
    Refused,
}

fn invalid_recovery_encoding() -> HttpError {
    HttpError::NotMcp {
        at: String::new(),
        cause: "the recovery answer is not UTF-8".to_string(),
    }
}

/// Reads the events of an SSE answer until the event with `want` (6.3 rule 2).
/// A request of the server is answered with its own `POST`; a notification and
/// every other answer go to `recv` as they come.
/// The whole stream is within the answer wait (6.3 rule 8): a server that
/// sends a byte now and then does not keep it open.
async fn read_sse(shared: &Arc<Shared>, body: Incoming, want: Option<Value>, private_recovery: bool) -> Result<Step, HttpError> {
    match tokio::time::timeout(shared.waits.answer, read_events(shared, body, want, private_recovery)).await {
        Err(_) => Err(HttpError::Timeout {
            at: shared.info.at.clone(),
        }),
        Ok(result) => result,
    }
}

async fn read_events(shared: &Arc<Shared>, mut body: Incoming, want: Option<Value>, private_recovery: bool) -> Result<Step, HttpError> {
    let at = shared.info.at.clone();
    let mut reader = SseReader::new();
    loop {
        let frame = match body.frame().await {
            None => return Ok(Step::Done(None)),
            Some(Err(error)) => {
                return Err(HttpError::Unreachable {
                    at,
                    cause: error.to_string(),
                });
            }
            Some(Ok(frame)) => frame,
        };
        let Some(data) = frame.data_ref() else { continue };
        let events = reader.push(data);
        if private_recovery && reader.invalid_utf8 {
            return Err(invalid_recovery_encoding());
        }
        if reader.is_over() {
            return Err(HttpError::TooLarge { at });
        }
        for event in events {
            if event.len() > MCP_MESSAGE_MAX_BYTES {
                return Err(HttpError::TooLarge { at });
            }
            let value: Value = serde_json::from_str(&event).map_err(|_| HttpError::NotMcp {
                at: at.clone(),
                cause: "an event is not JSON".to_string(),
            })?;
            if is_server_request(&value) {
                let shared = shared.clone();
                let reply = server_reply(&value);
                tokio::spawn(async move {
                    post_message(&shared, &reply).await;
                });
                continue;
            }
            let ours = want
                .as_ref()
                .is_some_and(|id| value.get("method").is_none() && value.get("id") == Some(id));
            // Only the matching initialize reply is private to recovery.
            let event = shared.answer(value, event, !private_recovery || !ours)?;
            if ours {
                return Ok(Step::Done(Some(event)));
            }
            if shared.outgoing.send(Ok(event)).is_err() {
                return Ok(Step::Done(None));
            }
        }
    }
}

/// One `POST` of `message`, with the headers of 6.3 rule 1.
async fn one_post(
    shared: &Arc<Shared>,
    message: &str,
    is_initialize: bool,
    token: &mut Option<Secret>,
    private_recovery: bool,
) -> Result<Step, HttpError> {
    let info = &shared.info;
    let at = info.at.clone();
    let mut builder = Request::builder()
        .method("POST")
        .uri(info.path_query.clone())
        .header(HOST, info.authority.clone())
        .header(CONTENT_TYPE, "application/json")
        .header(ACCEPT, ACCEPT_VALUE);
    if !is_initialize {
        if let Some(session) = shared.session.lock().ok().and_then(|session| session.clone()) {
            builder = builder.header(SESSION_HEADER, session);
        }
        builder = builder.header(PROTOCOL_HEADER, shared.version.clone());
    }
    match &shared.login {
        LoginHeader::None => {}
        LoginHeader::Header { name, value } => {
            builder = shared.header(builder, name, value);
        }
        LoginHeader::Bearer(source) => {
            if token.is_none() {
                *token = Some(source.token().await?);
            }
            if let Some(token) = token {
                builder = builder.header("authorization", format!("Bearer {}", token.expose()));
            }
        }
    }
    let request = builder
        .body(Full::new(Bytes::copy_from_slice(message.as_bytes())))
        .map_err(|error| HttpError::Unreachable {
            at: at.clone(),
            cause: error.to_string(),
        })?;
    let response = round_trip(info, shared.tls.as_ref(), shared.waits, request).await?;
    let status = response.status().as_u16();
    if shared.header_keys.is_some() && matches!(status, 401 | 402 | 403 | 429) {
        // A session on a refusal is ambiguous. Never store it, even for DELETE.
        if response.headers().contains_key(SESSION_HEADER) {
            return Err(HttpError::Refused { at });
        }
        if is_initialize && shared.keys().is_some_and(|keys| !keys.remaining.as_slice().is_empty()) {
            // A truncated or stalled response is not a completed refusal.
            tokio::time::timeout(shared.waits.answer, read_limited(response.into_body(), MCP_MESSAGE_MAX_BYTES, &at))
                .await
                .map_err(|_| HttpError::Timeout { at })??;
        }
        return Ok(Step::Refused);
    }
    if (shared.header_keys.is_none() || (is_initialize && status == 200))
        && let Some(session) = response.headers().get(SESSION_HEADER).and_then(|value| value.to_str().ok())
        && let Ok(mut current) = shared.session.lock()
    {
        *current = Some(session.to_string());
    }
    match status {
        200 => {
            let content_type = response
                .headers()
                .get(CONTENT_TYPE)
                .and_then(|value| value.to_str().ok())
                .unwrap_or("")
                .to_string();
            let want = serde_json::from_str::<Value>(message)
                .ok()
                .and_then(|value| value.get("id").cloned());
            if content_type.starts_with("application/json") {
                let body =
                    match tokio::time::timeout(shared.waits.answer, read_limited(response.into_body(), MCP_MESSAGE_MAX_BYTES, &at)).await {
                        Err(_) => return Err(HttpError::Timeout { at }),
                        Ok(result) => result?,
                    };
                let text = if private_recovery {
                    String::from_utf8(body).map_err(|_| invalid_recovery_encoding())?
                } else {
                    String::from_utf8_lossy(&body).into_owned()
                };
                let value: Value = serde_json::from_str(&text).map_err(|_| HttpError::NotMcp {
                    at: at.clone(),
                    cause: "the answer is not JSON".to_string(),
                })?;
                if is_server_request(&value) {
                    let shared = shared.clone();
                    let reply = server_reply(&value);
                    tokio::spawn(async move {
                        post_message(&shared, &reply).await;
                    });
                    Ok(Step::Done(None))
                } else {
                    Ok(Step::Done(Some(shared.answer(value, text, !private_recovery)?)))
                }
            } else if content_type.starts_with("text/event-stream") {
                read_sse(shared, response.into_body(), want, private_recovery).await
            } else {
                Err(HttpError::NotMcp {
                    at,
                    cause: if shared.header_keys.is_some() {
                        "unsupported response type".to_string()
                    } else {
                        format!("the body has the type {content_type}")
                    },
                })
            }
        }
        202 => Ok(Step::Done(None)),
        401 if matches!(shared.login, LoginHeader::Bearer(_)) => Ok(Step::Unauthorized),
        401 => Ok(Step::Refused),
        404 => {
            let has_session = shared.session.lock().map(|session| session.is_some()).unwrap_or(false);
            if !is_initialize && has_session {
                Ok(Step::SessionLost)
            } else {
                Err(HttpError::NotMcp {
                    at,
                    cause: "the server answered 404".to_string(),
                })
            }
        }
        status if (300..400).contains(&status) => Err(HttpError::Redirect { at }),
        status => Err(HttpError::NotMcp {
            at,
            cause: format!("the server answered {status}"),
        }),
    }
}

/// A completed POST can also be a notification or a JSON-RPC error. Only a
/// matching success authorizes another tool request. Decode the envelope
/// directly so duplicate IDs or results cannot hide a conflicting answer.
fn confirms_recovery(init: &str, reply: &str) -> bool {
    #[derive(serde::Deserialize)]
    struct Response {
        jsonrpc: String,
        id: Value,
        result: Value,
        #[serde(flatten)]
        extra: serde_json::Map<String, Value>,
    }

    let (Ok(request), Ok(response)) = (serde_json::from_str::<Value>(init), serde_json::from_str::<Response>(reply)) else {
        return false;
    };
    response.jsonrpc == "2.0"
        && (response.id.is_string() || response.id.is_number())
        && request.get("id") == Some(&response.id)
        && response.result.is_object()
        && !response.extra.contains_key("error")
        && !response.extra.contains_key("method")
}

/// Runs one message: the `401` refresh and the `404` `initialize` of 6.3 rules
/// 3 and 4, one time each.
async fn run(
    shared: &Arc<Shared>,
    message: &str,
    first_initialize: bool,
    mut active: Option<watch::Receiver<()>>,
) -> Result<Option<String>, HttpError> {
    let is_initialize = message_method(message).as_deref() == Some("initialize");
    if is_initialize && let Ok(mut init) = shared.init_message.lock() {
        *init = Some(message.to_string());
    }
    let at = shared.info.at.clone();
    let mut token: Option<Secret> = None;
    let mut refreshed = false;
    let mut reinited = false;
    loop {
        let post = one_post(shared, message, is_initialize, &mut token, false);
        // Let a recovery initialize finish for the other callers. Check the
        // original call again before starting its POST on the new session.
        let step = if let Some(call) = active.as_mut() {
            tokio::select! {
                biased;
                _ = call.changed() => return Ok(None),
                result = post => result?,
            }
        } else {
            post.await?
        };
        match step {
            Step::Done(text) => return Ok(text),
            Step::Refused => {
                if first_initialize
                    && !shared.outgoing.is_closed()
                    && let Some(mut keys) = shared.keys()
                    && let Some(next) = keys.remaining.next()
                {
                    keys.replacement = Some(next);
                    continue;
                }
                return Err(HttpError::Refused { at });
            }
            Step::Unauthorized => {
                if refreshed {
                    return Err(HttpError::NeedsLogin);
                }
                refreshed = true;
                let LoginHeader::Bearer(source) = &shared.login else {
                    return Err(HttpError::NeedsLogin);
                };
                let source = source.clone();
                let used = token.clone().ok_or(HttpError::NeedsLogin)?;
                let fresh = source.refused(&used).await.map_err(|_| HttpError::NeedsLogin)?;
                token = Some(fresh);
            }
            Step::SessionLost => {
                if reinited || is_initialize {
                    return Err(HttpError::NotMcp {
                        at,
                        cause: "the session was lost".to_string(),
                    });
                }
                reinited = true;
                if let Ok(mut session) = shared.session.lock() {
                    *session = None;
                }
                let init = shared
                    .init_message
                    .lock()
                    .ok()
                    .and_then(|init| init.clone())
                    .ok_or_else(|| HttpError::NotMcp {
                        at: at.clone(),
                        cause: "there is no initialize to repeat".to_string(),
                    })?;
                let mut no_token = None;
                let recovery = one_post(shared, &init, true, &mut no_token, shared.header_keys.is_some()).await;
                // The reader is shared. An error from a cancelled request would fail unrelated calls.
                if active.as_ref().is_some_and(|call| call.has_changed().is_err()) {
                    if let Err(error) = recovery {
                        tracing::debug!(kind = ?std::mem::discriminant(&error), "session recovery failed after cancellation");
                    }
                    return Ok(None);
                }
                match recovery? {
                    Step::Done(_) if shared.header_keys.is_none() => {}
                    Step::Done(Some(reply)) if confirms_recovery(&init, &reply) => {}
                    _ => {
                        return Err(HttpError::NotMcp {
                            at: if shared.header_keys.is_some() { String::new() } else { at },
                            cause: "the initialize again failed".to_string(),
                        });
                    }
                }
            }
        }
    }
}

/// Runs one message and hands its answer or its error to `recv`.
async fn perform(shared: Arc<Shared>, message: String, deadline: Option<tokio::time::Instant>, active: Option<watch::Receiver<()>>) {
    let result = if let Some(deadline) = deadline {
        // The MCP reader can go away while a POST waits. Its detached task
        // must not start another attempt or give each key a fresh deadline.
        let result = tokio::select! {
            biased;
            _ = shared.outgoing.closed() => return,
            _ = tokio::time::sleep_until(deadline) => Err(HttpError::Timeout { at: shared.info.at.clone() }),
            result = run(&shared, &message, true, None) => result,
        };
        if let Some(mut keys) = shared.keys() {
            keys.remaining = Default::default();
        }
        result
    } else {
        run(&shared, &message, false, active).await
    };
    match result {
        Ok(Some(text)) => {
            let _ = shared.outgoing.send(Ok(text));
        }
        Ok(None) => {}
        Err(error) => {
            let _ = shared.outgoing.send(Err(client_error(&error)));
        }
    }
}

/// The answer to a request of the server (6.3 rule 2).
fn server_reply(request: &Value) -> String {
    if request.get("method").and_then(Value::as_str) == Some("ping") {
        serde_json::json!({"jsonrpc": "2.0", "id": request.get("id"), "result": {}}).to_string()
    } else {
        serde_json::json!({
            "jsonrpc": "2.0",
            "id": request.get("id"),
            "error": {"code": -32601, "message": "Method not found"},
        })
        .to_string()
    }
}

/// One plain `POST`, its body read to its end and dropped. It answers a request
/// of the server and never reads a stream, so it holds no recursion.
async fn post_message(shared: &Arc<Shared>, message: &str) {
    let info = &shared.info;
    let at = info.at.clone();
    let mut builder = Request::builder()
        .method("POST")
        .uri(info.path_query.clone())
        .header(HOST, info.authority.clone())
        .header(CONTENT_TYPE, "application/json")
        .header(ACCEPT, ACCEPT_VALUE);
    if let Some(session) = shared.session.lock().ok().and_then(|session| session.clone()) {
        builder = builder.header(SESSION_HEADER, session);
    }
    builder = builder.header(PROTOCOL_HEADER, shared.version.clone());
    match &shared.login {
        LoginHeader::None => {}
        LoginHeader::Header { name, value } => {
            builder = shared.header(builder, name, value);
        }
        LoginHeader::Bearer(source) => {
            if let Ok(token) = source.token().await {
                builder = builder.header("authorization", format!("Bearer {}", token.expose()));
            }
        }
    }
    let request = match builder.body(Full::new(Bytes::copy_from_slice(message.as_bytes()))) {
        Ok(request) => request,
        Err(error) => {
            tracing::debug!(%error, "a POST to the server is not built");
            return;
        }
    };
    match round_trip(info, shared.tls.as_ref(), shared.waits, request).await {
        Ok(response) => {
            let _ = tokio::time::timeout(shared.waits.answer, read_limited(response.into_body(), MCP_MESSAGE_MAX_BYTES, &at)).await;
        }
        Err(error) => tracing::debug!(%error, "a POST to the server failed"),
    }
}

/// The `DELETE` at the stop (6.3 rule 3), within the connect wait; an error is
/// only logged.
async fn delete(shared: &Arc<Shared>) {
    let info = &shared.info;
    let at = info.at.clone();
    let mut builder = Request::builder()
        .method("DELETE")
        .uri(info.path_query.clone())
        .header(HOST, info.authority.clone());
    if let Some(session) = shared.session.lock().ok().and_then(|session| session.clone()) {
        builder = builder.header(SESSION_HEADER, session);
    }
    match &shared.login {
        LoginHeader::None => {}
        LoginHeader::Header { name, value } => {
            builder = shared.header(builder, name, value);
        }
        LoginHeader::Bearer(source) => {
            if let Ok(token) = source.token().await {
                builder = builder.header("authorization", format!("Bearer {}", token.expose()));
            }
        }
    }
    let request = match builder.body(Full::new(Bytes::new())) {
        Ok(request) => request,
        Err(error) => {
            tracing::debug!(%error, "the DELETE at the stop is not built");
            return;
        }
    };
    // The whole DELETE, its answer included, is within the connect wait (6.3 rule 3).
    let waits = HttpWaits {
        connect: shared.waits.connect,
        answer: shared.waits.connect,
    };
    match round_trip(info, shared.tls.as_ref(), waits, request).await {
        Ok(response) => {
            if tokio::time::timeout(waits.connect, read_limited(response.into_body(), MCP_MESSAGE_MAX_BYTES, &at))
                .await
                .is_err()
            {
                // No URL in the log of the engine (section 15): a service can keep its key in the path.
                tracing::debug!("the answer of the DELETE at the stop took too long");
            }
        }
        Err(error) => tracing::debug!(%error, "the DELETE at the stop failed"),
    }
}

/// A message that carries a `method` and an `id` is a request of the server.
fn is_server_request(value: &Value) -> bool {
    value.get("method").is_some() && value.get("id").is_some_and(|id| !id.is_null())
}

/// The `method` of a message, when it has one.
fn message_method(message: &str) -> Option<String> {
    serde_json::from_str::<Value>(message)
        .ok()
        .and_then(|value| value.get("method").and_then(Value::as_str).map(str::to_string))
}

/// The fixed text of an `HttpError` becomes the error of the transport; the two
/// kinds that the client knows are kept as themselves.
fn client_error(error: &HttpError) -> McpClientError {
    match error {
        HttpError::TooLarge { .. } => McpClientError::TooLarge,
        HttpError::Timeout { .. } => McpClientError::Timeout,
        other => McpClientError::Transport(other.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// F1E (finding 10): the DELETE at the stop gives up after the connect
    /// wait. The old one waited the answer wait (`MCP_CALL_MAX` in the engine).
    #[tokio::test]
    async fn e407_delete_at_stop_ends_within_the_connect_wait() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("a listener");
        let url = format!("http://{}/mcp", listener.local_addr().expect("an address"));
        // Accepts and never answers.
        let holder = tokio::spawn(async move {
            let mut held = Vec::new();
            while let Ok((socket, _)) = listener.accept().await {
                held.push(socket);
            }
        });
        let waits = HttpWaits {
            connect: Duration::from_millis(300),
            answer: Duration::from_secs(60),
        };
        let transport = HttpTransport::new(&url, LoginHeader::None, "2025-06-18", waits).expect("a valid URL");
        *transport.shared.session.lock().expect("the session") = Some("s".to_string());
        let ended = tokio::time::timeout(Duration::from_secs(3), delete(&transport.shared)).await;
        holder.abort();
        assert!(ended.is_ok(), "the DELETE ended within the connect wait");
    }

    /// F1E (finding 4): bytes with no line end are not held above the limit.
    #[test]
    fn e407_sse_reader_holds_no_more_than_the_limit() {
        let mut reader = SseReader::new();
        let piece = vec![b'x'; MCP_MESSAGE_MAX_BYTES / 2];
        assert!(reader.push(b"data: ").is_empty());
        assert!(reader.push(&piece).is_empty());
        assert!(!reader.is_over());
        assert!(reader.push(&piece).is_empty());
        assert!(!reader.is_over(), "an event at the limit is kept");
        assert!(reader.push(b"x").is_empty());
        assert!(reader.is_over());
        assert!(reader.buffer.is_empty() && reader.data.is_empty());
    }

    #[test]
    fn e407_sse_event_at_the_limit_split_over_lines_is_kept() {
        let mut reader = SseReader::new();
        let half = "x".repeat(MCP_MESSAGE_MAX_BYTES / 2);
        // Two lines joined by one line end: the limit minus one byte.
        let line = format!("data: {half}\n");
        assert!(reader.push(line.as_bytes()).is_empty());
        assert!(reader.push(format!("data: {}", &half[2..]).as_bytes()).is_empty());
        assert!(!reader.is_over());
        let events = reader.push(b"x\n\n");
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].len(), MCP_MESSAGE_MAX_BYTES);
    }

    #[test]
    fn e407_sse_event_split_over_three_pushes() {
        let mut reader = SseReader::new();
        assert!(reader.push(b"data: {\"a\"").is_empty());
        assert!(reader.push(b":1}").is_empty());
        let events = reader.push(b"\n\n");
        assert_eq!(events, vec!["{\"a\":1}".to_string()]);
    }

    #[test]
    fn e407_sse_data_with_and_without_a_space() {
        let mut reader = SseReader::new();
        let events = reader.push(b"data:with-space\ndata: no-space\n\n");
        assert_eq!(events, vec!["with-space\nno-space".to_string()]);
        let events = reader.push(b"data:\n\n");
        assert_eq!(events, vec![String::new()]);
    }

    #[test]
    fn e407_sse_comment_line_is_ignored() {
        let mut reader = SseReader::new();
        let events = reader.push(b": keep-alive\ndata: one\n\n");
        assert_eq!(events, vec!["one".to_string()]);
    }

    #[test]
    fn e407_sse_line_end_of_crlf() {
        let mut reader = SseReader::new();
        let events = reader.push(b"event: message\r\ndata: two\r\n\r\n");
        assert_eq!(events, vec!["two".to_string()]);
    }

    #[test]
    fn e407_sse_other_event_is_skipped() {
        let mut reader = SseReader::new();
        let events = reader.push(b"event: endpoint\ndata: gone\n\ndata: kept\n\n");
        assert_eq!(events, vec!["kept".to_string()]);
    }
}
