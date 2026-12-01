//! Acceptance tests of card E407: the Streamable HTTP transport of an outside
//! MCP server, its event streams, TLS and the small `request` function
//! (CONTRACTS-4.md sections 3, 6.1, 6.3, 16.1 and 18). Each test server
//! listens on `127.0.0.1:0`.

#[path = "support/http_server.rs"]
mod http_server;

use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_agent::mcp_client::{McpClientError, McpTransport};
use bastion_core::Secret;
use bastion_core::limits::MCP_MESSAGE_MAX_BYTES;
use bastion_net::mcp_http::{HttpError, HttpTransport, HttpWaits, LoginHeader, TokenSource, request};
use http_server::{Reply, Request, TestServer, closed_port, deaf_listener, fixture, mute_listener, sse_event};
use serde_json::{Value, json};

/// The protocol version that the client passes to the transport.
const VERSION: &str = "2025-06-18";
/// The longest that any one step of a test may take.
const PATIENCE: Duration = Duration::from_secs(10);
/// Waits of the transport that a good test never reaches.
const WAITS: HttpWaits = HttpWaits {
    connect: Duration::from_secs(5),
    answer: Duration::from_secs(5),
};

const REFUSED: &str = "The server refused the login.";
const REDIRECT: &str = "The server answered with a redirect.";
const NOT_MCP: &str = "The server did not speak MCP.";
const TIMEOUT: &str = "The server did not answer in time.";
const CERTIFICATE: &str = "The certificate of the server is not valid.";
const NEEDS_LOGIN: &str = "Log in to use this server.";

/// The environment variable that tells a child run of the certificate test
/// that `SSL_CERT_FILE` holds the fixture as its only root.
const TRUSTED_RUN: &str = "BASTION_E407_FIXTURE_IS_TRUSTED";

fn transport(url: &str, login: LoginHeader) -> HttpTransport {
    HttpTransport::new(url, login, VERSION, WAITS).expect("a valid URL")
}

fn initialize(id: u64) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "method": "initialize",
        "params": {"protocolVersion": VERSION, "capabilities": {}, "clientInfo": {"name": "bastion", "version": "test"}}
    })
}

fn initialized() -> Value {
    json!({"jsonrpc": "2.0", "method": "notifications/initialized"})
}

fn tools_list(id: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/list", "params": {}})
}

fn answer(id: &Value, result: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "result": result})
}

fn init_answer(id: &Value) -> Value {
    answer(
        id,
        json!({"protocolVersion": VERSION, "capabilities": {"tools": {}}, "serverInfo": {"name": "test", "version": "1"}}),
    )
}

/// A plain MCP answer to each request: `initialize`, `tools/list`, a
/// notification or an answer of the client (`202`).
fn plain_mcp(r: &Request) -> Reply {
    let body = r.json();
    let id = body.get("id").cloned().unwrap_or(Value::Null);
    match body.get("method").and_then(Value::as_str) {
        Some("initialize") => Reply::json(&init_answer(&id)),
        Some("tools/list") => Reply::json(&answer(&id, json!({"tools": []}))),
        Some(_) if id.is_null() => Reply::status(202),
        Some(_) => Reply::json(&answer(&id, json!({}))),
        None => Reply::status(202),
    }
}

async fn send<T: McpTransport>(t: &mut T, message: &Value) {
    tokio::time::timeout(PATIENCE, t.send(message.to_string()))
        .await
        .expect("send returns in time")
        .expect("send is accepted");
}

async fn recv_json<T: McpTransport>(t: &mut T) -> Value {
    let text = tokio::time::timeout(PATIENCE, t.recv())
        .await
        .expect("a message in time")
        .expect("no error")
        .expect("the connection is open");
    serde_json::from_str(&text).expect("a JSON message")
}

/// Every message up to the answer with `id` (compared as a JSON value), and that answer.
async fn recv_answer<T: McpTransport>(t: &mut T, id: &Value) -> (Vec<Value>, Value) {
    let mut seen = Vec::new();
    loop {
        let message = recv_json(t).await;
        if message.get("id") == Some(id) && message.get("method").is_none() {
            return (seen, message);
        }
        seen.push(message);
    }
}

/// Sends `message` and returns the error that `send` or a later `recv` gives,
/// within `limit`. A message that comes instead fails the test.
async fn failure<T: McpTransport>(t: &mut T, message: &Value, limit: Duration) -> McpClientError {
    tokio::time::timeout(limit, async {
        if let Err(error) = t.send(message.to_string()).await {
            return error;
        }
        match t.recv().await {
            Err(error) => error,
            Ok(Some(text)) => panic!("a message came where an error was due: {text}"),
            Ok(None) => panic!("the connection ended with no error"),
        }
    })
    .await
    .expect("the error comes in time")
}

/// The error of the transport carries the fixed text of section 18.
fn assert_text(error: &McpClientError, text: &str) {
    assert!(error.to_string().contains(text), "expected {text:?}, got {error:?}");
}

/// The POSTs whose JSON-RPC body has this `method`.
fn posts_of(server: &TestServer, method: &str) -> Vec<Request> {
    server
        .requests()
        .into_iter()
        .filter(|r| r.method == "POST" && r.rpc_method().as_deref() == Some(method))
        .collect()
}

#[tokio::test]
async fn e407_json_answer() {
    let server = TestServer::start(plain_mcp).await;
    let mut t = transport(&server.url("/mcp?x=1"), LoginHeader::None);

    send(&mut t, &initialize(1)).await;
    assert_eq!(recv_json(&mut t).await, init_answer(&json!(1)));
    send(&mut t, &initialized()).await;
    send(&mut t, &tools_list(json!(2))).await;
    // The `202` of the notification gives no message: the next one is the list.
    assert_eq!(recv_json(&mut t).await, answer(&json!(2), json!({"tools": []})));

    let requests = server.requests();
    assert_eq!(requests.len(), 3);
    for r in &requests {
        assert_eq!(r.method, "POST");
        assert_eq!(r.target, "/mcp?x=1");
    }
    assert_eq!(requests[0].json(), initialize(1));
    assert_eq!(requests[1].json(), initialized());
    assert_eq!(requests[2].json(), tools_list(json!(2)));
}

#[tokio::test]
async fn e407_sse_answer_with_other_events() {
    let notification = json!({"jsonrpc": "2.0", "method": "notifications/tools/list_changed"});
    let other_answer = answer(&json!("7"), json!({"text": "an answer to the id \"7\", a text"}));
    let the_answer = answer(&json!(7), json!({"tools": []}));
    let (o, a) = (other_answer.clone(), the_answer.clone());
    let server = TestServer::start(move |_r| {
        Reply::sse()
            // A comment line and a skipped event.
            .piece(
                Duration::ZERO,
                format!(
                    ": keep-alive\n{}",
                    sse_event(Some("endpoint"), r#"{"jsonrpc":"2.0","method":"skipped/event"}"#)
                ),
            )
            // An event of two `data:` lines.
            .piece(
                Duration::from_millis(20),
                sse_event(
                    Some("message"),
                    "{\"jsonrpc\":\"2.0\",\n\"method\":\"notifications/tools/list_changed\"}",
                ),
            )
            .piece(
                Duration::from_millis(20),
                "id: 41\nretry: 1000\n".to_string() + &sse_event(None, &o.to_string()),
            )
            .piece(Duration::from_millis(20), sse_event(None, &a.to_string()))
            // The stream stays open: the answer must come before its end.
            .hang_after(Duration::from_secs(60))
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);

    send(&mut t, &tools_list(json!(7))).await;
    let (seen, got) = recv_answer(&mut t, &json!(7)).await;
    assert_eq!(got, the_answer);
    assert!(
        seen.contains(&notification),
        "the notification of the stream comes through recv: {seen:?}"
    );
    assert!(
        !seen.iter().any(|m| m.get("method") == Some(&json!("skipped/event"))),
        "an event other than `message` is skipped: {seen:?}"
    );
}

#[tokio::test]
async fn e407_server_request_in_sse_is_answered() {
    let server = TestServer::start(|r| {
        let body = r.json();
        if body.get("method").is_none() {
            // An answer of the client to a request of the server.
            return Reply::status(202);
        }
        let id = body.get("id").cloned().unwrap_or(Value::Null);
        let ping = r#"{"jsonrpc":"2.0","id":"srv-1","method":"ping"}"#;
        let roots = r#"{"jsonrpc":"2.0","id":9,"method":"roots/list"}"#;
        Reply::sse()
            // Line ends of `\r\n`.
            .piece(Duration::ZERO, format!("event: message\r\ndata: {ping}\r\n\r\n"))
            .piece(Duration::from_millis(20), sse_event(None, roots))
            .piece(
                Duration::from_millis(20),
                sse_event(None, &answer(&id, json!({"tools": []})).to_string()),
            )
            .hang_after(Duration::from_secs(60))
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);

    send(&mut t, &tools_list(json!(3))).await;
    let (_, got) = recv_answer(&mut t, &json!(3)).await;
    assert_eq!(got, answer(&json!(3), json!({"tools": []})));

    let pong = server
        .wait_for(PATIENCE, 1, |r| r.method == "POST" && r.json().get("id") == Some(&json!("srv-1")))
        .await;
    assert_eq!(pong.len(), 1, "the ping of the server gets one POST");
    assert_eq!(pong[0].json(), json!({"jsonrpc": "2.0", "id": "srv-1", "result": {}}));
    assert_eq!(pong[0].target, "/mcp");

    let refused = server
        .wait_for(PATIENCE, 1, |r| r.method == "POST" && r.json().get("id") == Some(&json!(9)))
        .await;
    assert_eq!(refused.len(), 1, "the other request of the server gets one POST");
    let body = refused[0].json();
    assert_eq!(body["jsonrpc"], json!("2.0"));
    assert_eq!(body["error"]["code"], json!(-32601));
    assert!(body.get("result").is_none());
}

#[tokio::test]
async fn e407_session_header_after_initialize() {
    let server = TestServer::start(|r| {
        let reply = plain_mcp(r);
        if r.rpc_method().as_deref() == Some("initialize") {
            reply.header("Mcp-Session-Id", "session-abc")
        } else {
            reply
        }
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);

    send(&mut t, &initialize(1)).await;
    recv_answer(&mut t, &json!(1)).await;
    send(&mut t, &initialized()).await;
    send(&mut t, &tools_list(json!(2))).await;
    recv_answer(&mut t, &json!(2)).await;

    let requests = server.requests();
    assert_eq!(requests.len(), 3);
    assert_eq!(requests[0].header("mcp-session-id"), None, "initialize has no session yet");
    assert_eq!(
        requests[0].header("mcp-protocol-version"),
        None,
        "initialize has no protocol version header"
    );
    for r in &requests[1..] {
        assert_eq!(r.header("mcp-session-id"), Some("session-abc"));
        assert_eq!(r.header("mcp-protocol-version"), Some(VERSION));
    }
}

#[tokio::test]
async fn e407_404_runs_initialize_again_once() {
    let inits = Arc::new(AtomicU32::new(0));
    let counter = inits.clone();
    let server = TestServer::start(move |r| {
        let body = r.json();
        let id = body.get("id").cloned().unwrap_or(Value::Null);
        match body.get("method").and_then(Value::as_str) {
            Some("initialize") => {
                let n = counter.fetch_add(1, Ordering::SeqCst) + 1;
                Reply::json(&init_answer(&id)).header("Mcp-Session-Id", &format!("s{n}"))
            }
            // The first session is lost on the server; the second one works for id 2.
            Some("tools/list") if id == json!(2) && r.header("mcp-session-id") == Some("s2") => {
                Reply::json(&answer(&id, json!({"tools": []})))
            }
            Some("tools/list") => Reply::status(404),
            _ => Reply::status(202),
        }
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);

    send(&mut t, &initialize(1)).await;
    recv_answer(&mut t, &json!(1)).await;
    send(&mut t, &initialized()).await;
    send(&mut t, &tools_list(json!(2))).await;
    let (_, got) = recv_answer(&mut t, &json!(2)).await;
    assert_eq!(got, answer(&json!(2), json!({"tools": []})));
    assert_eq!(inits.load(Ordering::SeqCst), 2, "one initialize again after the 404");
    let calls = posts_of(&server, "tools/list");
    assert_eq!(calls.len(), 2);
    assert_eq!(calls[0].header("mcp-session-id"), Some("s1"));
    assert_eq!(calls[1].header("mcp-session-id"), Some("s2"));
    let again = &posts_of(&server, "initialize")[1];
    assert_eq!(again.json()["method"], json!("initialize"));

    // A 404 again after the new initialize: the call fails, one initialize only.
    failure(&mut t, &tools_list(json!(3)), PATIENCE).await;
    assert_eq!(inits.load(Ordering::SeqCst), 3, "only one initialize again for one call");
    let third: Vec<Request> = posts_of(&server, "tools/list")
        .into_iter()
        .filter(|r| r.json()["id"] == json!(3))
        .collect();
    assert_eq!(third.len(), 2, "the call is sent again one time only");
}

/// A token source that counts its refreshes: each refresh gives `tok-<n>`.
struct CountingTokens {
    current: Mutex<String>,
    refused: Mutex<Vec<String>>,
    next: AtomicU32,
}

impl TokenSource for CountingTokens {
    fn token(&self) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<Secret, HttpError>> + Send + '_>> {
        Box::pin(async move { Ok(Secret::new(self.current.lock().expect("lock").clone())) })
    }

    fn refused(&self, token: &Secret) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<Secret, HttpError>> + Send + '_>> {
        let old = token.expose().to_string();
        Box::pin(async move {
            self.refused.lock().expect("lock").push(old);
            let fresh = format!("tok-{}", self.next.fetch_add(1, Ordering::SeqCst));
            *self.current.lock().expect("lock") = fresh.clone();
            Ok(Secret::new(fresh))
        })
    }
}

#[tokio::test]
async fn e407_401_refreshes_once_then_needs_login() {
    let accepted: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(Some("Bearer tok-1".to_string())));
    let shared = accepted.clone();
    let server = TestServer::start(move |r| {
        let ok = shared
            .lock()
            .expect("lock")
            .as_deref()
            .is_some_and(|a| r.header("authorization") == Some(a));
        if ok { plain_mcp(r) } else { Reply::status(401) }
    })
    .await;
    let tokens = Arc::new(CountingTokens {
        current: Mutex::new("tok-0".to_string()),
        refused: Mutex::new(Vec::new()),
        next: AtomicU32::new(1),
    });
    let mut t = transport(&server.url("/mcp"), LoginHeader::Bearer(tokens.clone()));

    send(&mut t, &initialize(1)).await;
    let (_, got) = recv_answer(&mut t, &json!(1)).await;
    assert_eq!(got, init_answer(&json!(1)));
    assert_eq!(
        *tokens.refused.lock().expect("lock"),
        vec!["tok-0".to_string()],
        "one refresh with the refused token"
    );
    let inits = posts_of(&server, "initialize");
    assert_eq!(inits.len(), 2);
    assert_eq!(inits[0].header("authorization"), Some("Bearer tok-0"));
    assert_eq!(inits[1].header("authorization"), Some("Bearer tok-1"));

    // The server refuses every token now: one refresh, one call again, then the login.
    *accepted.lock().expect("lock") = None;
    let error = failure(&mut t, &tools_list(json!(2)), PATIENCE).await;
    assert_text(&error, NEEDS_LOGIN);
    assert_eq!(tokens.refused.lock().expect("lock").len(), 2, "exactly one more refresh");
    let calls = posts_of(&server, "tools/list");
    assert_eq!(calls.len(), 2, "the call is sent again one time");
    assert_eq!(calls[0].header("authorization"), Some("Bearer tok-1"));
    assert_eq!(calls[1].header("authorization"), Some("Bearer tok-2"));
}

#[tokio::test]
async fn e407_401_with_header_is_refused() {
    let server = TestServer::start(|_r| Reply::status(401)).await;
    let login = LoginHeader::Header {
        name: "X-Api-Key".to_string(),
        value: Secret::new("key-e407".to_string()),
    };
    let mut t = transport(&server.url("/mcp"), login);
    let error = failure(&mut t, &initialize(1), PATIENCE).await;
    assert_text(&error, REFUSED);
    assert_eq!(server.requests().len(), 1, "no second try with a header login");

    let none_server = TestServer::start(|_r| Reply::status(401)).await;
    let mut t = transport(&none_server.url("/mcp"), LoginHeader::None);
    let error = failure(&mut t, &initialize(1), PATIENCE).await;
    assert_text(&error, REFUSED);
    assert_eq!(none_server.requests().len(), 1);
}

#[tokio::test]
async fn e407_redirect_is_not_followed() {
    let elsewhere = TestServer::start(plain_mcp).await;
    let target = elsewhere.url("/mcp");
    let (t302, t307) = (target.clone(), target.clone());
    let server = TestServer::start(move |_r| Reply::status(302).header("Location", &t302)).await;
    let server307 = TestServer::start(move |_r| Reply::status(307).header("Location", &t307)).await;
    let login = LoginHeader::Header {
        name: "X-Api-Key".to_string(),
        value: Secret::new("key-e407".to_string()),
    };

    let mut t = transport(&server.url("/mcp"), login.clone());
    let error = failure(&mut t, &initialize(1), PATIENCE).await;
    assert_text(&error, REDIRECT);
    let mut t = transport(&server307.url("/mcp"), login);
    let error = failure(&mut t, &initialize(1), PATIENCE).await;
    assert_text(&error, REDIRECT);

    // `request` gives the 3xx to its caller and follows nothing either.
    let got = tokio::time::timeout(PATIENCE, request("GET", &server.url("/x"), &[], None, 1024, WAITS, true))
        .await
        .expect("in time")
        .expect("a 3xx is an answer");
    assert_eq!(got.status, 302);
    assert!(
        got.headers.iter().any(|(n, v)| n == "location" && *v == target),
        "header names in lower case"
    );
    assert!(elsewhere.requests().is_empty(), "the place of the redirect got nothing");
}

/// A JSON-RPC answer of exactly `size` bytes.
fn padded_answer(id: u64, size: usize) -> String {
    let base = json!({"jsonrpc": "2.0", "id": id, "result": {"pad": ""}}).to_string();
    let text = json!({"jsonrpc": "2.0", "id": id, "result": {"pad": "x".repeat(size - base.len())}}).to_string();
    assert_eq!(text.len(), size);
    text
}

#[tokio::test]
async fn e407_body_above_max_fails() {
    let server = TestServer::start(|r| {
        let id = r.json()["id"].as_u64().unwrap_or(0);
        match id {
            1 => Reply::bytes(200, "application/json", padded_answer(1, MCP_MESSAGE_MAX_BYTES).into_bytes()),
            2 => Reply::bytes(200, "application/json", padded_answer(2, MCP_MESSAGE_MAX_BYTES + 1).into_bytes()),
            _ => Reply::sse().piece(Duration::ZERO, sse_event(None, &padded_answer(id, MCP_MESSAGE_MAX_BYTES + 1))),
        }
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);

    send(&mut t, &tools_list(json!(1))).await;
    let (_, got) = recv_answer(&mut t, &json!(1)).await;
    assert_eq!(got.to_string().len(), MCP_MESSAGE_MAX_BYTES, "a body at the limit passes");

    for id in [2, 3] {
        let error = failure(&mut t, &tools_list(json!(id)), PATIENCE).await;
        assert!(
            matches!(error, McpClientError::TooLarge) || error.to_string().contains(NOT_MCP),
            "a body above the limit fails the call: {error:?}"
        );
    }

    // `request` keeps its own limit.
    let small = TestServer::start(|r| Reply::bytes(200, "text/plain", vec![b'a'; if r.path() == "/at" { 100 } else { 101 }])).await;
    let at = request("GET", &small.url("/at"), &[], None, 100, WAITS, true)
        .await
        .expect("a body at the limit");
    assert_eq!(at.body.len(), 100);
    let above = request("GET", &small.url("/above"), &[], None, 100, WAITS, true)
        .await
        .err()
        .expect("above the limit");
    assert!(matches!(above, HttpError::TooLarge { .. }), "got {above:?}");
}

#[tokio::test]
async fn e407_header_value_is_sent() {
    let server = TestServer::start(plain_mcp).await;
    let login = LoginHeader::Header {
        name: "X-Api-Key".to_string(),
        value: Secret::new("key-e407-value".to_string()),
    };
    let mut t = transport(&server.url("/mcp"), login);

    send(&mut t, &initialize(1)).await;
    recv_answer(&mut t, &json!(1)).await;
    send(&mut t, &initialized()).await;
    send(&mut t, &tools_list(json!(2))).await;
    recv_answer(&mut t, &json!(2)).await;

    let requests = server.requests();
    assert_eq!(requests.len(), 3);
    for r in &requests {
        assert_eq!(r.header("x-api-key"), Some("key-e407-value"));
        assert_eq!(r.header("authorization"), None);
        assert!(r.header("content-type").is_some_and(|v| v.starts_with("application/json")), "{r:?}");
        let accept = r.header("accept").unwrap_or("");
        assert!(
            accept.contains("application/json") && accept.contains("text/event-stream"),
            "accept: {accept}"
        );
    }
    assert_eq!(requests[0].header("mcp-protocol-version"), None);
    assert_eq!(requests[1].header("mcp-protocol-version"), Some(VERSION));
    assert_eq!(requests[2].header("mcp-protocol-version"), Some(VERSION));

    // `request` sends the headers that it is given.
    let got = request(
        "POST",
        &server.url("/other"),
        &[("X-One", "1"), ("Content-Type", "text/plain")],
        Some(b"hi".to_vec()),
        1024,
        WAITS,
        true,
    )
    .await
    .expect("an answer");
    assert_eq!(got.status, 202);
    let last = server.requests().pop().expect("the request");
    assert_eq!(last.method, "POST");
    assert_eq!(last.target, "/other");
    assert_eq!(last.header("x-one"), Some("1"));
    assert_eq!(last.body, b"hi");
}

#[tokio::test]
async fn e407_connect_time_limit() {
    let short = HttpWaits {
        connect: Duration::from_millis(200),
        answer: Duration::from_millis(300),
    };
    // A listener that never accepts: nothing ever answers.
    let (_deaf, deaf_addr) = deaf_listener().await;
    let mut t = HttpTransport::new(&format!("http://{deaf_addr}/mcp"), LoginHeader::None, VERSION, short).expect("a valid URL");
    let error = failure(&mut t, &initialize(1), Duration::from_secs(3)).await;
    assert!(
        matches!(error, McpClientError::Timeout) || error.to_string().contains(TIMEOUT),
        "got {error:?}"
    );

    // A listener that accepts and stays silent: the TLS handshake counts in the connect wait.
    let (mute, mute_addr) = mute_listener().await;
    let tls_waits = HttpWaits {
        connect: Duration::from_millis(200),
        answer: Duration::from_secs(60),
    };
    let mut t = HttpTransport::new(&format!("https://{mute_addr}/mcp"), LoginHeader::None, VERSION, tls_waits).expect("a valid URL");
    let error = failure(&mut t, &initialize(1), Duration::from_secs(3)).await;
    assert!(
        matches!(error, McpClientError::Timeout) || error.to_string().contains(TIMEOUT),
        "got {error:?}"
    );

    let got = tokio::time::timeout(
        Duration::from_secs(3),
        request("GET", &format!("https://{mute_addr}/x"), &[], None, 1024, tls_waits, false),
    )
    .await
    .expect("the connect wait holds");
    assert!(matches!(got, Err(HttpError::Timeout { .. })), "got {:?}", got.err());
    let got = tokio::time::timeout(
        Duration::from_secs(3),
        request("GET", &format!("http://{deaf_addr}/x"), &[], None, 1024, short, true),
    )
    .await
    .expect("the answer wait holds");
    let error = got.err().expect("no answer");
    assert!(matches!(error, HttpError::Timeout { .. }), "got {error:?}");
    assert_eq!(error.to_string(), TIMEOUT);
    mute.abort();
}

#[tokio::test]
async fn e407_https_with_untrusted_certificate_fails() {
    let trusted_run = std::env::var_os(TRUSTED_RUN).is_some();
    let server = TestServer::start_tls(plain_mcp).await;
    let url = server.url("/mcp");

    if trusted_run {
        // The child run: `SSL_CERT_FILE` holds the fixture, so it connects.
        let got = request(
            "POST",
            &url,
            &[("Content-Type", "application/json")],
            Some(initialize(1).to_string().into_bytes()),
            1024 * 1024,
            WAITS,
            false,
        )
        .await
        .expect("the fixture is a root here");
        assert_eq!(got.status, 200);
        let mut t = transport(&url, LoginHeader::None);
        send(&mut t, &initialize(1)).await;
        assert_eq!(recv_answer(&mut t, &json!(1)).await.1, init_answer(&json!(1)));
        return;
    }

    // The roots of the system do not hold the self-signed fixture.
    let mut t = transport(&url, LoginHeader::None);
    let error = failure(&mut t, &initialize(1), PATIENCE).await;
    assert_text(&error, CERTIFICATE);
    let error = request("GET", &url, &[], None, 1024, WAITS, false)
        .await
        .err()
        .expect("not trusted");
    assert!(matches!(error, HttpError::Certificate { .. }), "got {error:?}");
    assert_eq!(error.to_string(), CERTIFICATE);

    // A second run with the fixture as its only root (`rustls-native-certs`
    // reads `SSL_CERT_FILE`): the same server connects, so an empty root set
    // or a refusal of every certificate cannot pass this test.
    let exe = std::env::current_exe().expect("the test binary");
    let output = tokio::time::timeout(
        Duration::from_secs(60),
        tokio::process::Command::new(exe)
            .args([
                "--exact",
                "e407_https_with_untrusted_certificate_fails",
                "--test-threads=1",
                "--nocapture",
            ])
            .env(TRUSTED_RUN, "1")
            .env("SSL_CERT_FILE", fixture("self-signed.pem"))
            .env_remove("SSL_CERT_DIR")
            .output(),
    )
    .await
    .expect("the child run ends in time")
    .expect("the child run starts");
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        output.status.success() && stdout.contains("1 passed"),
        "the run with the fixture as root failed:\n{stdout}\n{stderr}"
    );
}

#[tokio::test]
async fn e407_http_only_on_loopback() {
    for url in [
        "http://example.com/mcp",
        "http://10.0.0.1/mcp",
        "http://127.0.0.2:8080/mcp",
        "ftp://127.0.0.1/mcp",
    ] {
        assert!(
            HttpTransport::new(url, LoginHeader::None, VERSION, WAITS).is_err(),
            "{url} is refused"
        );
    }
    for url in ["https://user:pw@example.com/mcp", "https://example.com/mcp#part", "not a url"] {
        assert!(
            HttpTransport::new(url, LoginHeader::None, VERSION, WAITS).is_err(),
            "{url} is refused"
        );
    }
    for url in [
        "http://127.0.0.1:1/mcp",
        "http://[::1]:1/mcp",
        "http://localhost:1/mcp",
        "https://example.com/mcp?q=1",
    ] {
        assert!(
            HttpTransport::new(url, LoginHeader::None, VERSION, WAITS).is_ok(),
            "{url} is allowed"
        );
    }

    let server = TestServer::start(|_r| Reply::status(200)).await;
    let refused = request("GET", &server.url("/x"), &[], None, 1024, WAITS, false).await;
    assert!(refused.is_err(), "loopback http needs allow_loopback_http");
    assert!(server.requests().is_empty(), "nothing was sent");
    let got = request("GET", &server.url("/x"), &[], None, 1024, WAITS, true)
        .await
        .expect("allowed");
    assert_eq!(got.status, 200);
    assert!(
        request("GET", "http://example.com/x", &[], None, 1024, WAITS, true).await.is_err(),
        "remote http is never allowed"
    );
}

/// Neither the `Display` nor the `Debug` of an error holds a marker.
fn assert_clean(error: &dyn std::fmt::Debug, display: String, markers: &[&str]) {
    let debug = format!("{error:?}");
    for marker in markers {
        assert!(!display.contains(marker), "{marker} in the Display: {display}");
        assert!(!debug.contains(marker), "{marker} in the Debug: {debug}");
    }
}

#[tokio::test]
async fn e407_errors_have_no_query() {
    let query = "q-marker-e407-3f9a";
    let secret = "s-marker-e407-71c2";
    let markers = [query, secret];
    let login = || LoginHeader::Header {
        name: "X-Api-Key".to_string(),
        value: Secret::new(secret.to_string()),
    };

    // Errors of `new`.
    for url in [
        format!("http://example.com/mcp?token={query}"),
        format!("https://user:{query}@example.com/mcp"),
        format!("https://example.com/mcp?t={query}#frag"),
    ] {
        let error = HttpTransport::new(&url, login(), VERSION, WAITS).err().expect("refused");
        assert_clean(&error, error.to_string(), &markers);
    }

    let refusing = TestServer::start(|_r| Reply::status(401)).await;
    let redirecting = TestServer::start(move |_r| Reply::status(302).header("Location", "http://127.0.0.1:1/x")).await;
    let not_mcp = TestServer::start(move |_r| Reply::bytes(200, "text/html", format!("<p>{query}</p>").into_bytes())).await;
    let large =
        TestServer::start(|_r| Reply::bytes(200, "application/json", padded_answer(1, MCP_MESSAGE_MAX_BYTES + 1).into_bytes())).await;
    let tls = TestServer::start_tls(plain_mcp).await;
    let (_deaf, deaf_addr) = deaf_listener().await;
    let closed = closed_port().await;
    let short = HttpWaits {
        connect: Duration::from_millis(200),
        answer: Duration::from_millis(300),
    };

    let urls = [
        refusing.url(&format!("/mcp?token={query}")),
        redirecting.url(&format!("/mcp?token={query}")),
        not_mcp.url(&format!("/mcp?token={query}")),
        large.url(&format!("/mcp?token={query}")),
        tls.url(&format!("/mcp?token={query}")),
        format!("http://{deaf_addr}/mcp?token={query}"),
        format!("http://127.0.0.1:{closed}/mcp?token={query}"),
    ];
    for url in &urls {
        let mut t = HttpTransport::new(url, login(), VERSION, short).expect("a valid URL");
        let error = failure(&mut t, &initialize(1), PATIENCE).await;
        assert_clean(&error, error.to_string(), &markers);
    }

    // `request`: the error names the origin and the path, never the query.
    for url in [
        tls.url(&format!("/mcp?token={query}")),
        large.url(&format!("/mcp?token={query}")),
        format!("http://{deaf_addr}/mcp?token={query}"),
        format!("http://127.0.0.1:{closed}/mcp?token={query}"),
    ] {
        let error = request("GET", &url, &[("X-Api-Key", secret)], None, 1024, short, true)
            .await
            .err()
            .expect("an error");
        assert_clean(&error, error.to_string(), &markers);
        let debug = format!("{error:?}");
        assert!(
            debug.contains("127.0.0.1") && debug.contains("/mcp"),
            "the error names the origin and the path: {debug}"
        );
    }
}

#[tokio::test]
async fn e407_delete_at_stop() {
    let server = TestServer::start(|r| {
        if r.method == "DELETE" {
            return Reply::status(200);
        }
        let reply = plain_mcp(r);
        if r.rpc_method().as_deref() == Some("initialize") {
            reply.header("Mcp-Session-Id", "session-to-end")
        } else {
            reply
        }
    })
    .await;
    let login = LoginHeader::Header {
        name: "X-Api-Key".to_string(),
        value: Secret::new("key-e407".to_string()),
    };
    let mut t = transport(&server.url("/mcp"), login);
    send(&mut t, &initialize(1)).await;
    recv_answer(&mut t, &json!(1)).await;
    // The end of the transport is its stop: E407 gives it a `Drop` that sends the DELETE.
    #[allow(clippy::drop_non_drop)]
    drop(t);

    let deletes = server.wait_for(PATIENCE, 1, |r| r.method == "DELETE").await;
    assert_eq!(deletes.len(), 1, "one DELETE at the stop");
    assert_eq!(deletes[0].target, "/mcp");
    assert_eq!(deletes[0].header("mcp-session-id"), Some("session-to-end"));
}

/// F1E (finding 4): an SSE event with no line end above the limit fails the
/// call at once. The old reader held every byte and waited for the line end.
#[tokio::test]
async fn e407_sse_without_line_end_above_max_fails() {
    let server = TestServer::start(|r| {
        let mut body = b"data: ".to_vec();
        body.extend(std::iter::repeat_n(b'x', MCP_MESSAGE_MAX_BYTES + 1));
        match r.rpc_method().as_deref() {
            Some("tools/list") => Reply::sse().piece(Duration::ZERO, body).hang_after(Duration::from_secs(60)),
            _ => plain_mcp(r),
        }
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);
    let error = failure(&mut t, &tools_list(json!(1)), Duration::from_secs(3)).await;
    assert!(matches!(error, McpClientError::TooLarge), "{error:?}");
}

/// F1E (finding 4): many `data:` lines with no empty line count as one event.
#[tokio::test]
async fn e407_sse_data_lines_without_an_end_above_max_fail() {
    let server = TestServer::start(|r| {
        let line = format!("data: {}\n", "x".repeat(1_000_000));
        let mut reply = Reply::sse();
        for _ in 0..5 {
            reply = reply.piece(Duration::ZERO, line.clone());
        }
        match r.rpc_method().as_deref() {
            Some("tools/list") => reply.hang_after(Duration::from_secs(60)),
            _ => plain_mcp(r),
        }
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);
    let error = failure(&mut t, &tools_list(json!(1)), Duration::from_secs(3)).await;
    assert!(matches!(error, McpClientError::TooLarge), "{error:?}");
}

/// F1E (finding 10): the answer wait holds for the whole stream. The old code
/// timed each frame, so a comment every 100 ms kept the call open.
#[tokio::test]
async fn e407_sse_stream_has_one_time_limit() {
    let server = TestServer::start(|r| match r.rpc_method().as_deref() {
        Some("tools/list") => {
            let mut reply = Reply::sse();
            for _ in 0..40 {
                reply = reply.piece(Duration::from_millis(100), ": keep-alive\n");
            }
            reply.hang_after(Duration::from_secs(60))
        }
        _ => plain_mcp(r),
    })
    .await;
    let waits = HttpWaits {
        connect: Duration::from_secs(5),
        answer: Duration::from_millis(500),
    };
    let mut t = HttpTransport::new(&server.url("/mcp"), LoginHeader::None, VERSION, waits).expect("a valid URL");
    let error = failure(&mut t, &tools_list(json!(1)), Duration::from_secs(2)).await;
    assert!(matches!(error, McpClientError::Timeout), "{error:?}");
}

/// F1E (finding 11): `tools/list` is posted only after `initialized` was
/// answered. The old `send` posted both at once.
#[tokio::test]
async fn e407_notification_is_answered_before_the_next_post() {
    let slow = Duration::from_millis(300);
    let server = TestServer::start(move |r| match r.rpc_method().as_deref() {
        Some("notifications/initialized") => Reply::status(202).delay(slow),
        _ => plain_mcp(r),
    })
    .await;
    let mut t = transport(&server.url("/mcp"), LoginHeader::None);
    send(&mut t, &initialize(1)).await;
    recv_answer(&mut t, &json!(1)).await;
    send(&mut t, &initialized()).await;
    send(&mut t, &tools_list(json!(2))).await;
    recv_answer(&mut t, &json!(2)).await;
    let first = posts_of(&server, "notifications/initialized");
    let then = posts_of(&server, "tools/list");
    assert_eq!((first.len(), then.len()), (1, 1));
    let gap = then[0].received.saturating_duration_since(first[0].received);
    assert!(gap >= slow - Duration::from_millis(50), "tools/list came {gap:?} after initialized");
}

/// Every log line of the thread, as text.
#[derive(Clone, Default)]
struct Capture(Arc<Mutex<String>>);

struct LogLine(String);

impl tracing::field::Visit for LogLine {
    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        self.0.push_str(&format!(" {}={:?}", field.name(), value));
    }
}

impl tracing::Subscriber for Capture {
    fn enabled(&self, _: &tracing::Metadata<'_>) -> bool {
        true
    }
    fn new_span(&self, _: &tracing::span::Attributes<'_>) -> tracing::span::Id {
        tracing::span::Id::from_u64(1)
    }
    fn record(&self, _: &tracing::span::Id, _: &tracing::span::Record<'_>) {}
    fn record_follows_from(&self, _: &tracing::span::Id, _: &tracing::span::Id) {}
    fn event(&self, event: &tracing::Event<'_>) {
        let mut line = LogLine(String::new());
        event.record(&mut line);
        self.0.lock().unwrap_or_else(|p| p.into_inner()).push_str(&(line.0 + "\n"));
    }
    fn enter(&self, _: &tracing::span::Id) {}
    fn exit(&self, _: &tracing::span::Id) {}
}

/// Code check 3, finding 12: the line of an answer to the DELETE at the stop
/// that takes too long names no URL, also at the debug level (section 15: a
/// service can keep its key in the path). The old line held the origin and
/// the path.
#[tokio::test]
async fn e407_slow_delete_at_stop_logs_no_url() {
    let log = Capture::default();
    // The test runs on one thread, and so does the task of the DELETE.
    let _guard = tracing::subscriber::set_default(log.clone());
    let server = TestServer::start(|r| {
        if r.method == "DELETE" {
            return Reply::status(200).piece(Duration::ZERO, "x").hang_after(Duration::from_secs(30));
        }
        let reply = plain_mcp(r);
        if r.rpc_method().as_deref() == Some("initialize") {
            reply.header("Mcp-Session-Id", "session-to-end")
        } else {
            reply
        }
    })
    .await;
    let waits = HttpWaits {
        connect: Duration::from_millis(300),
        answer: Duration::from_secs(5),
    };
    let mut t = HttpTransport::new(&server.url("/mcp/key-in-the-path"), LoginHeader::None, VERSION, waits).expect("a valid URL");
    send(&mut t, &initialize(1)).await;
    recv_answer(&mut t, &json!(1)).await;
    drop(t);
    let end = tokio::time::Instant::now() + PATIENCE;
    let line = loop {
        let text = log.0.lock().unwrap_or_else(|p| p.into_inner()).clone();
        if let Some(line) = text.lines().find(|line| line.contains("the DELETE at the stop took too long")) {
            break line.to_string();
        }
        assert!(tokio::time::Instant::now() < end, "no line for the slow DELETE: {text}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    };
    assert!(!line.contains("127.0.0.1") && !line.contains("key-in-the-path"), "{line}");
}
