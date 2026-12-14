//! Ordered static headers, only against local synthetic MCP endpoints.

#[path = "support/http_server.rs"]
mod http_server;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use bastion_agent::mcp_client::{McpClientError, McpTransport};
use bastion_core::Secret;
use bastion_core::limits::{SECRET_MAX_BYTES, VAULT_KEYS_MAX};
use bastion_net::mcp_http::{HttpError, HttpTransport, HttpWaits};
use http_server::{Reply, Request, TestServer, sse_event};
use serde_json::json;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::time::timeout;

const VERSION: &str = "2025-06-18";
const NAME: &str = "X-Example";
const WAIT: Duration = Duration::from_secs(3);
const WAITS: HttpWaits = HttpWaits {
    connect: WAIT,
    answer: WAIT,
};

fn keys(count: usize) -> Vec<Secret> {
    (1..=count).map(|i| Secret::new(format!("sample-{i}"))).collect()
}

fn transport(server: &TestServer, count: usize) -> Result<HttpTransport, HttpError> {
    HttpTransport::with_header_keys(&server.url("/mcp"), NAME, keys(count), VERSION, WAITS)
}

fn slot(request: &Request) -> Option<usize> {
    if request.headers.iter().filter(|(name, _)| name.eq_ignore_ascii_case(NAME)).count() != 1 {
        return None;
    }
    request.header(NAME)?.strip_prefix("sample-")?.parse().ok()
}

fn check_order(server: &TestServer, expected: &[usize]) {
    let calls = server.requests();
    assert_eq!(calls.len(), expected.len());
    for (request, index) in calls.iter().zip(expected) {
        assert_eq!(slot(request), Some(*index));
    }
}

fn request(method: &str, id: u64) -> String {
    json!({"jsonrpc":"2.0", "id":id, "method":method, "params":{}}).to_string()
}

fn success(id: u64) -> Reply {
    Reply::json(&json!({"jsonrpc":"2.0", "id":id, "result":{}}))
}

async fn send(t: &mut HttpTransport, message: String) {
    assert!(t.send(message).await.is_ok());
}

async fn receive(t: &mut HttpTransport) -> Result<Option<String>, McpClientError> {
    let Ok(result) = timeout(WAIT + WAIT, t.recv()).await else {
        panic!("no transport outcome")
    };
    result
}

async fn exchange(t: &mut HttpTransport, method: &str, id: u64) -> Result<Option<String>, McpClientError> {
    send(t, request(method, id)).await;
    receive(t).await
}

#[test]
fn e4107_rejects_bad_lists_before_use() {
    let invalid = |name, values| HttpTransport::with_header_keys("http://127.0.0.1/mcp", name, values, VERSION, WAITS).is_err();
    for name in [
        "",
        "bad header",
        "HOST",
        "Mcp-Session-Id",
        "Mcp-Protocol-Version",
        "Accept",
        "Content-Length",
        "Content-Type",
    ] {
        assert!(invalid(name, keys(1)));
    }
    assert!(invalid(NAME, vec![]));
    assert!(invalid(NAME, keys(VAULT_KEYS_MAX + 1)));
    for value in [
        "",
        "sample-1",
        " space",
        "space ",
        "a\tb",
        "a\r\nb",
        "a\0b",
        &"x".repeat(SECRET_MAX_BYTES + 1),
    ] {
        let mut values = keys(1);
        values.push(Secret::new(value.into()));
        assert!(invalid(NAME, values));
    }
}

#[tokio::test]
async fn e4107_each_refusal_advances_once_then_pins_without_a_session() -> Result<(), HttpError> {
    let server = TestServer::start(|r| match r.rpc_method().as_deref() {
        Some("initialize") if r.json()["id"] == 1 => match slot(r) {
            Some(1) => Reply::status(401),
            Some(2) => Reply::status(402),
            Some(3) => Reply::status(403),
            Some(4) => Reply::status(429),
            _ => success(1),
        },
        Some("notifications/initialized") => Reply::status(202),
        _ => Reply::status(401),
    })
    .await;
    for _ in 0..2 {
        let mut t = transport(&server, 6)?;
        assert!(matches!(exchange(&mut t, "initialize", 1).await, Ok(Some(_))));
        send(&mut t, json!({"jsonrpc":"2.0","method":"notifications/initialized"}).to_string()).await;
        assert!(exchange(&mut t, "tools/call", 2).await.is_err());
        assert!(exchange(&mut t, "initialize", 3).await.is_err());
    }
    check_order(&server, &[1, 2, 3, 4, 5, 5, 5, 5, 1, 2, 3, 4, 5, 5, 5, 5]);
    assert!(server.requests().iter().all(|r| r.header("mcp-session-id").is_none()));
    Ok(())
}

#[tokio::test]
async fn e4107_server_reply_session_recovery_and_delete_keep_the_accepted_header() -> Result<(), HttpError> {
    let sessions = AtomicUsize::new(0);
    let server = TestServer::start(move |r| match r.rpc_method().as_deref() {
        Some("initialize") if slot(r) == Some(1) => Reply::status(403),
        Some("initialize") if sessions.fetch_add(1, Ordering::SeqCst) == 0 => {
            let ping = json!({"jsonrpc":"2.0","method":"ping","id":9});
            let done = json!({"jsonrpc":"2.0","id":1,"result":{}});
            Reply::sse().header("Mcp-Session-Id", "one").piece(
                Duration::ZERO,
                sse_event(None, &ping.to_string()) + &sse_event(None, &done.to_string()),
            )
        }
        Some("initialize") => success(1).header("Mcp-Session-Id", "two"),
        Some("tools/list") if r.header("mcp-session-id") == Some("one") => Reply::status(404),
        Some("tools/list") => success(2),
        _ => Reply::status(401),
    })
    .await;
    let mut t = transport(&server, 3)?;
    assert!(matches!(exchange(&mut t, "initialize", 1).await, Ok(Some(_))));
    assert_eq!(
        server
            .wait_for(WAIT, 1, |r| r.json()["id"] == 9 && r.json()["result"].is_object())
            .await
            .len(),
        1
    );
    assert!(matches!(exchange(&mut t, "tools/list", 2).await, Ok(Some(_))));
    assert!(exchange(&mut t, "tools/call", 3).await.is_err());
    drop(t);
    assert_eq!(server.wait_for(WAIT, 1, |r| r.method == "DELETE").await.len(), 1);
    check_order(&server, &[1, 2, 2, 2, 2, 2, 2, 2]);
    for (r, session) in server
        .requests()
        .iter()
        .zip([None, None, Some("one"), Some("one"), None, Some("two"), Some("two"), Some("two")])
    {
        assert!(r.header("mcp-session-id") == session);
    }
    Ok(())
}

#[tokio::test]
async fn e4107_refused_recovery_neither_rotates_nor_replays_the_tool() -> Result<(), HttpError> {
    let sessions = AtomicUsize::new(0);
    let server = TestServer::start(move |r| match r.rpc_method().as_deref() {
        Some("initialize") if sessions.fetch_add(1, Ordering::SeqCst) == 0 => success(1).header("Mcp-Session-Id", "one"),
        Some("initialize") => Reply::status(429),
        _ => Reply::status(404),
    })
    .await;
    let mut t = transport(&server, 2)?;
    assert!(matches!(exchange(&mut t, "initialize", 1).await, Ok(Some(_))));
    assert!(exchange(&mut t, "tools/call", 2).await.is_err());
    check_order(&server, &[1, 1, 1]);
    assert_eq!(
        server
            .requests()
            .iter()
            .filter(|r| r.rpc_method().as_deref() == Some("tools/call"))
            .count(),
        1
    );
    Ok(())
}

#[tokio::test]
async fn e4107_exhaustion_and_non_initial_messages_never_restart_the_list() -> Result<(), HttpError> {
    let server = TestServer::start(|_| Reply::bytes(429, "text/plain", b"fixture-body".to_vec())).await;
    let mut t = transport(&server, 3)?;
    let result = exchange(&mut t, "initialize", 1).await;
    assert!(matches!(result, Err(McpClientError::Transport(ref message)) if message == "The server refused the login."));
    assert!(exchange(&mut t, "initialize", 2).await.is_err());
    check_order(&server, &[1, 2, 3, 3]);

    for first in [
        request("tools/call", 1),
        json!({"jsonrpc":"2.0","method":"initialize"}).to_string(),
        json!({"jsonrpc":"2.0","method":"notifications/initialized"}).to_string(),
        json!({"jsonrpc":"2.0","id":4,"result":{}}).to_string(),
    ] {
        let server = TestServer::start(|_| Reply::status(401)).await;
        let mut t = transport(&server, 2)?;
        send(&mut t, first).await;
        assert!(receive(&mut t).await.is_err());
        assert!(exchange(&mut t, "initialize", 2).await.is_err());
        check_order(&server, &[1, 1]);
    }
    Ok(())
}

#[tokio::test]
async fn e4107_redirect_other_status_malformed_and_accepted_errors_are_terminal() -> Result<(), HttpError> {
    let elsewhere = TestServer::start(|_| success(1)).await;
    for reply in [
        Reply::status(307).header("Location", &elsewhere.url("/redirect")),
        Reply::status(500),
        Reply::status(408),
        Reply::status(401).header("Mcp-Session-Id", "ambiguous"),
        Reply::bytes(200, "application/json", b"{".to_vec()),
        Reply::bytes(200, "text/plain", b"fixture-body".to_vec()),
    ] {
        let server = TestServer::start(move |_| reply.clone()).await;
        let mut t = transport(&server, 2)?;
        assert!(exchange(&mut t, "initialize", 1).await.is_err());
        assert!(exchange(&mut t, "tools/call", 2).await.is_err());
        check_order(&server, &[1, 1]);
        assert!(server.requests().iter().all(|r| r.header("mcp-session-id").is_none()));
    }
    assert!(elsewhere.requests().is_empty());
    for stream in [false, true] {
        let server = TestServer::start(move |r| {
            let error = json!({"jsonrpc":"2.0","id":1,"error":{"code":401,"message":r.header(NAME),"data":"fixture-details"}});
            if stream {
                Reply::sse().piece(Duration::ZERO, sse_event(None, &error.to_string()))
            } else {
                Reply::json(&error)
            }
        })
        .await;
        let mut t = transport(&server, 2)?;
        let response = exchange(&mut t, "initialize", 1).await;
        let expected = json!({"jsonrpc":"2.0","id":1,"error":{"code":401,"message":"The server returned an error."}});
        let encoded = expected.to_string();
        assert!(matches!(response, Ok(Some(text)) if text == encoded));
        check_order(&server, &[1]);
    }
    Ok(())
}

#[tokio::test]
async fn e4107_notifications_and_successes_are_unchanged() -> Result<(), HttpError> {
    let notice = json!({"jsonrpc":"2.0","method":"notifications/tools/list_changed","params":{"message":"changed"}}).to_string();
    let success = json!({"jsonrpc":"2.0","id":1,"result":{"message":"ready","error":false}}).to_string();
    let stream = sse_event(None, &notice) + &sse_event(None, &success);
    let server = TestServer::start(move |_| Reply::sse().piece(Duration::ZERO, stream.clone())).await;
    let mut t = transport(&server, 2)?;
    assert!(matches!(exchange(&mut t, "initialize", 1).await, Ok(Some(text)) if text == notice));
    assert!(matches!(receive(&mut t).await, Ok(Some(text)) if text == success));
    check_order(&server, &[1]);
    Ok(())
}

#[tokio::test]
async fn e4107_lost_connection_or_truncated_refusal_never_advances() -> Result<(), Box<dyn std::error::Error>> {
    for truncated in [false, true] {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
        let url = format!("http://{}/mcp", listener.local_addr()?);
        let mut t = HttpTransport::with_header_keys(&url, NAME, keys(2), VERSION, WAITS)?;
        send(&mut t, request("initialize", 1)).await;
        let (mut socket, _) = timeout(WAIT, listener.accept()).await??;
        let mut buffer = [0; 1024];
        assert!(timeout(WAIT, socket.read(&mut buffer)).await?? > 0);
        if truncated {
            socket.write_all(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 3\r\n\r\nx").await?;
        }
        drop(socket);
        tokio::select! {
            result = receive(&mut t) => assert!(result.is_err()),
            _ = listener.accept() => panic!("a second connection was made"),
        }
    }
    Ok(())
}

#[tokio::test]
async fn e4107_dropped_consumer_and_cancel_notification_stop_pending_fallback() -> Result<(), HttpError> {
    let delay = Duration::from_millis(150);
    for cancel in [true, false] {
        let server = TestServer::start(move |r| {
            if r.rpc_method().as_deref() == Some("initialize") {
                Reply::status(401).delay(delay)
            } else {
                Reply::status(202)
            }
        })
        .await;
        let mut t = transport(&server, 3)?;
        send(&mut t, request("initialize", 1)).await;
        assert_eq!(server.wait_for(WAIT, 1, |_| true).await.len(), 1);
        if cancel {
            send(
                &mut t,
                json!({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}).to_string(),
            )
            .await;
            assert!(receive(&mut t).await.is_err());
            check_order(&server, &[1, 1]);
        } else {
            drop(t);
            assert_eq!(server.wait_for(delay + delay, 2, |_| true).await.len(), 1);
        }
    }
    Ok(())
}

#[tokio::test]
async fn e4107_first_initialize_has_one_deadline_for_all_keys() -> Result<(), HttpError> {
    let waits = HttpWaits {
        connect: Duration::from_millis(400),
        answer: WAIT,
    };
    let server = TestServer::start(|_| Reply::status(429).delay(Duration::from_millis(260))).await;
    let mut t = HttpTransport::with_header_keys(&server.url("/mcp"), NAME, keys(3), VERSION, waits)?;
    assert!(matches!(exchange(&mut t, "initialize", 1).await, Err(McpClientError::Timeout)));
    check_order(&server, &[1, 2]);

    let server = TestServer::start(|_| Reply::silent()).await;
    let mut t = HttpTransport::with_header_keys(&server.url("/mcp"), NAME, keys(2), VERSION, waits)?;
    assert!(matches!(exchange(&mut t, "initialize", 1).await, Err(McpClientError::Timeout)));
    check_order(&server, &[1]);
    Ok(())
}
