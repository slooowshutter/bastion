//! An HTTP/1.1 test server on `127.0.0.1:0` for the tests of cards E407 and
//! E408. Each test scripts the answers with a handler; the server records
//! every request that it got. Plain HTTP, or TLS with the fixture
//! `tests/fixtures/self-signed.pem`.

#![allow(dead_code)]

use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::task::JoinHandle;

/// The largest request head that the server reads.
const HEAD_MAX: usize = 64 * 1024;

/// One request that the server got.
#[derive(Debug, Clone)]
pub struct Request {
    pub method: String,
    /// The path with its query, as sent.
    pub target: String,
    /// Names in lower case, in the order sent.
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
    /// The origin of this server: `http://127.0.0.1:<port>` or `https://…`.
    pub origin: String,
    /// When the whole request was read.
    pub received: std::time::Instant,
}

impl Request {
    /// The first value of a header (the name in any case).
    pub fn header(&self, name: &str) -> Option<&str> {
        let name = name.to_ascii_lowercase();
        self.headers.iter().find(|(n, _)| *n == name).map(|(_, v)| v.as_str())
    }

    /// The path without the query.
    pub fn path(&self) -> &str {
        self.target.split('?').next().unwrap_or("")
    }

    /// The body as JSON (`Null` when it does not parse).
    pub fn json(&self) -> serde_json::Value {
        serde_json::from_slice(&self.body).unwrap_or(serde_json::Value::Null)
    }

    /// The body as text.
    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }

    /// The JSON-RPC `method` of the body, when it has one.
    pub fn rpc_method(&self) -> Option<String> {
        self.json().get("method").and_then(|m| m.as_str()).map(str::to_string)
    }
}

/// A scripted answer.
#[derive(Debug, Clone)]
pub struct Reply {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    /// The body: each piece is written after its wait. More than one piece,
    /// or `hang_after`, is sent with `Transfer-Encoding: chunked`.
    pub pieces: Vec<(Duration, Vec<u8>)>,
    /// A wait before the head is written.
    pub delay: Duration,
    /// After the last piece, keep the body open this long before its end.
    pub hang_after: Option<Duration>,
    /// Write nothing at all and hold the connection.
    pub silent: bool,
}

impl Reply {
    /// A status with an empty body.
    pub fn status(status: u16) -> Reply {
        Reply {
            status,
            headers: Vec::new(),
            pieces: Vec::new(),
            delay: Duration::ZERO,
            hang_after: None,
            silent: false,
        }
    }

    /// `200` with a JSON body.
    pub fn json(value: &serde_json::Value) -> Reply {
        Reply::json_status(200, value)
    }

    /// A status with a JSON body.
    pub fn json_status(status: u16, value: &serde_json::Value) -> Reply {
        Reply::bytes(status, "application/json", value.to_string().into_bytes())
    }

    /// A status with a body of a content type.
    pub fn bytes(status: u16, content_type: &str, body: Vec<u8>) -> Reply {
        Reply::status(status)
            .header("Content-Type", content_type)
            .piece(Duration::ZERO, body)
    }

    /// `200` with a `text/event-stream` body. Add the events with `piece`.
    pub fn sse() -> Reply {
        Reply::status(200).header("Content-Type", "text/event-stream")
    }

    /// No answer at all: the connection stays open and silent.
    pub fn silent() -> Reply {
        Reply {
            silent: true,
            ..Reply::status(200)
        }
    }

    pub fn header(mut self, name: &str, value: &str) -> Reply {
        self.headers.push((name.to_string(), value.to_string()));
        self
    }

    pub fn piece(mut self, wait: Duration, bytes: impl Into<Vec<u8>>) -> Reply {
        self.pieces.push((wait, bytes.into()));
        self
    }

    pub fn delay(mut self, wait: Duration) -> Reply {
        self.delay = wait;
        self
    }

    pub fn hang_after(mut self, wait: Duration) -> Reply {
        self.hang_after = Some(wait);
        self
    }
}

/// One SSE event of `data` (one `data:` line for each line of it).
pub fn sse_event(event: Option<&str>, data: &str) -> String {
    let mut out = String::new();
    if let Some(event) = event {
        out.push_str(&format!("event: {event}\n"));
    }
    for line in data.split('\n') {
        out.push_str(&format!("data: {line}\n"));
    }
    out.push('\n');
    out
}

type Handler = Arc<dyn Fn(&Request) -> Reply + Send + Sync>;

/// A running test server. It stops when dropped.
pub struct TestServer {
    pub addr: SocketAddr,
    origin: String,
    requests: Arc<Mutex<Vec<Request>>>,
    task: JoinHandle<()>,
}

impl Drop for TestServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl TestServer {
    /// A plain HTTP server.
    pub async fn start(handler: impl Fn(&Request) -> Reply + Send + Sync + 'static) -> TestServer {
        TestServer::run(Arc::new(handler), None).await
    }

    /// A TLS server with the self-signed fixture certificate for `127.0.0.1`.
    pub async fn start_tls(handler: impl Fn(&Request) -> Reply + Send + Sync + 'static) -> TestServer {
        TestServer::run(Arc::new(handler), Some(tls_acceptor())).await
    }

    /// `http://127.0.0.1:<port>` (or `https://`).
    pub fn origin(&self) -> String {
        self.origin.clone()
    }

    /// The origin followed by `path`.
    pub fn url(&self, path: &str) -> String {
        format!("{}{path}", self.origin)
    }

    /// Every request so far, in the order they were read.
    pub fn requests(&self) -> Vec<Request> {
        self.requests.lock().expect("requests lock").clone()
    }

    /// Waits (at most `limit`) until `count` requests match `pred`; returns them.
    pub async fn wait_for(&self, limit: Duration, count: usize, pred: impl Fn(&Request) -> bool) -> Vec<Request> {
        let end = tokio::time::Instant::now() + limit;
        loop {
            let found: Vec<Request> = self.requests().into_iter().filter(|r| pred(r)).collect();
            if found.len() >= count || tokio::time::Instant::now() >= end {
                return found;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }

    async fn run(handler: Handler, tls: Option<tokio_rustls::TlsAcceptor>) -> TestServer {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind 127.0.0.1:0");
        let addr = listener.local_addr().expect("local addr");
        let scheme = if tls.is_some() { "https" } else { "http" };
        let origin = format!("{scheme}://{addr}");
        let requests = Arc::new(Mutex::new(Vec::new()));
        let shared = requests.clone();
        let own_origin = origin.clone();
        let task = tokio::spawn(async move {
            loop {
                let Ok((stream, _)) = listener.accept().await else { continue };
                let handler = handler.clone();
                let requests = shared.clone();
                let origin = own_origin.clone();
                let tls = tls.clone();
                tokio::spawn(async move {
                    match tls {
                        Some(acceptor) => {
                            if let Ok(stream) = acceptor.accept(stream).await {
                                serve(stream, handler, requests, origin).await;
                            }
                        }
                        None => serve(stream, handler, requests, origin).await,
                    }
                });
            }
        });
        TestServer {
            addr,
            origin,
            requests,
            task,
        }
    }
}

/// A listener on `127.0.0.1:0` that never accepts: a connect may finish in
/// the kernel, and nothing is ever read or written.
pub async fn deaf_listener() -> (TcpListener, String) {
    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind 127.0.0.1:0");
    let addr = listener.local_addr().expect("local addr");
    (listener, format!("127.0.0.1:{}", addr.port()))
}

/// A listener that accepts each connection and holds it, silent (a TLS
/// handshake never ends). The caller aborts the handle at its end.
pub async fn mute_listener() -> (JoinHandle<()>, String) {
    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind 127.0.0.1:0");
    let addr = listener.local_addr().expect("local addr");
    let task = tokio::spawn(async move {
        let mut held = Vec::new();
        while let Ok((stream, _)) = listener.accept().await {
            held.push(stream);
        }
    });
    (task, format!("127.0.0.1:{}", addr.port()))
}

/// A port of `127.0.0.1` where nothing listens.
pub async fn closed_port() -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind 127.0.0.1:0");
    listener.local_addr().expect("local addr").port()
}

/// The path of a fixture file.
pub fn fixture(name: &str) -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures").join(name)
}

fn tls_acceptor() -> tokio_rustls::TlsAcceptor {
    use rustls::pki_types::pem::PemObject;
    use rustls::pki_types::{CertificateDer, PrivateKeyDer};

    let certs: Vec<CertificateDer<'static>> = CertificateDer::pem_file_iter(fixture("self-signed.pem"))
        .expect("read self-signed.pem")
        .collect::<Result<_, _>>()
        .expect("parse self-signed.pem");
    let key = PrivateKeyDer::from_pem_file(fixture("self-signed.key")).expect("read self-signed.key");
    let config = rustls::ServerConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_safe_default_protocol_versions()
        .expect("protocol versions")
        .with_no_client_auth()
        .with_single_cert(certs, key)
        .expect("server certificate");
    tokio_rustls::TlsAcceptor::from(Arc::new(config))
}

/// Serves the requests of one connection (keep-alive) until it ends.
async fn serve<S: AsyncRead + AsyncWrite + Unpin>(mut stream: S, handler: Handler, requests: Arc<Mutex<Vec<Request>>>, origin: String) {
    let mut buffer = Vec::new();
    loop {
        let Some(request) = read_request(&mut stream, &mut buffer, &origin).await else {
            return;
        };
        let close = request.header("connection").is_some_and(|v| v.eq_ignore_ascii_case("close"));
        requests.lock().expect("requests lock").push(request.clone());
        let reply = handler(&request);
        if reply.silent {
            // Hold the connection open, silent, until the peer goes away.
            let mut sink = [0u8; 1024];
            while matches!(stream.read(&mut sink).await, Ok(n) if n > 0) {}
            return;
        }
        if write_reply(&mut stream, &request.method, reply).await.is_err() || close {
            return;
        }
    }
}

async fn read_more<S: AsyncRead + Unpin>(stream: &mut S, buffer: &mut Vec<u8>) -> Option<()> {
    let mut chunk = [0u8; 16 * 1024];
    match stream.read(&mut chunk).await {
        Ok(0) | Err(_) => None,
        Ok(n) => {
            buffer.extend_from_slice(&chunk[..n]);
            Some(())
        }
    }
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}

async fn read_request<S: AsyncRead + Unpin>(stream: &mut S, buffer: &mut Vec<u8>, origin: &str) -> Option<Request> {
    let head_end = loop {
        if let Some(i) = find(buffer, b"\r\n\r\n") {
            break i;
        }
        if buffer.len() > HEAD_MAX {
            return None;
        }
        read_more(stream, buffer).await?;
    };
    let head = String::from_utf8_lossy(&buffer[..head_end]).into_owned();
    buffer.drain(..head_end + 4);
    let mut lines = head.split("\r\n");
    let mut first = lines.next()?.split(' ');
    let method = first.next()?.to_string();
    let target = first.next()?.to_string();
    let headers: Vec<(String, String)> = lines
        .filter_map(|line| line.split_once(':'))
        .map(|(n, v)| (n.trim().to_ascii_lowercase(), v.trim().to_string()))
        .collect();
    let value = |name: &str| headers.iter().find(|(n, _)| n == name).map(|(_, v)| v.clone());
    let body = if value("transfer-encoding").is_some_and(|v| v.to_ascii_lowercase().contains("chunked")) {
        read_chunked(stream, buffer).await?
    } else {
        let length: usize = value("content-length").and_then(|v| v.parse().ok()).unwrap_or(0);
        while buffer.len() < length {
            read_more(stream, buffer).await?;
        }
        buffer.drain(..length).collect()
    };
    Some(Request {
        method,
        target,
        headers,
        body,
        origin: origin.to_string(),
        received: std::time::Instant::now(),
    })
}

async fn read_chunked<S: AsyncRead + Unpin>(stream: &mut S, buffer: &mut Vec<u8>) -> Option<Vec<u8>> {
    let mut body = Vec::new();
    loop {
        let line_end = loop {
            if let Some(i) = find(buffer, b"\r\n") {
                break i;
            }
            read_more(stream, buffer).await?;
        };
        let size_text = String::from_utf8_lossy(&buffer[..line_end]).into_owned();
        let size = usize::from_str_radix(size_text.split(';').next()?.trim(), 16).ok()?;
        buffer.drain(..line_end + 2);
        if size == 0 {
            // Trailers end with an empty line.
            loop {
                if let Some(i) = find(buffer, b"\r\n") {
                    let empty = i == 0;
                    buffer.drain(..i + 2);
                    if empty {
                        return Some(body);
                    }
                } else {
                    read_more(stream, buffer).await?;
                }
            }
        }
        while buffer.len() < size + 2 {
            read_more(stream, buffer).await?;
        }
        body.extend(buffer.drain(..size));
        buffer.drain(..2);
    }
}

fn reason(status: u16) -> &'static str {
    match status {
        200 => "OK",
        201 => "Created",
        202 => "Accepted",
        204 => "No Content",
        301 => "Moved Permanently",
        302 => "Found",
        307 => "Temporary Redirect",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        500 => "Internal Server Error",
        _ => "Status",
    }
}

async fn write_reply<S: AsyncWrite + Unpin>(stream: &mut S, method: &str, reply: Reply) -> std::io::Result<()> {
    if !reply.delay.is_zero() {
        tokio::time::sleep(reply.delay).await;
    }
    let chunked = reply.pieces.len() > 1 || reply.hang_after.is_some();
    let mut head = format!("HTTP/1.1 {} {}\r\n", reply.status, reason(reply.status));
    for (name, value) in &reply.headers {
        head.push_str(&format!("{name}: {value}\r\n"));
    }
    let no_body = method == "HEAD" || reply.status == 204 || reply.status == 304;
    if chunked {
        head.push_str("Transfer-Encoding: chunked\r\n");
    } else if !no_body {
        let length: usize = reply.pieces.iter().map(|(_, b)| b.len()).sum();
        head.push_str(&format!("Content-Length: {length}\r\n"));
    }
    head.push_str("\r\n");
    stream.write_all(head.as_bytes()).await?;
    stream.flush().await?;
    for (wait, bytes) in &reply.pieces {
        if !wait.is_zero() {
            tokio::time::sleep(*wait).await;
        }
        if chunked {
            if bytes.is_empty() {
                continue;
            }
            stream.write_all(format!("{:x}\r\n", bytes.len()).as_bytes()).await?;
            stream.write_all(bytes).await?;
            stream.write_all(b"\r\n").await?;
        } else {
            stream.write_all(bytes).await?;
        }
        stream.flush().await?;
    }
    if let Some(wait) = reply.hang_after {
        tokio::time::sleep(wait).await;
    }
    if chunked {
        stream.write_all(b"0\r\n\r\n").await?;
    }
    stream.flush().await
}
