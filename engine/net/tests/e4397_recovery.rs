//! The server can finish a call on another stream while its session is being restored.

#[path = "support/http_server.rs"]
mod http_server;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use bastion_agent::mcp_client::{McpClientError, McpTransport};
use bastion_core::Secret;
use bastion_net::mcp_http::{HttpTransport, HttpWaits};
use http_server::{Reply, TestServer, sse_event};
use serde_json::{Value, json};
use tokio::time::timeout;

const WAIT: Duration = Duration::from_secs(3);
type Failure = Box<dyn std::error::Error>;

fn stream(events: &[Value]) -> Reply {
    let data = events.iter().map(|v| sse_event(None, &v.to_string())).collect::<String>();
    Reply::sse().piece(Duration::ZERO, data).header("Mcp-Session-Id", "second")
}

async fn answer(transport: &mut HttpTransport) -> Result<Value, Failure> {
    let text = timeout(WAIT, transport.recv()).await??.ok_or("no answer")?;
    Ok(serde_json::from_str(&text)?)
}

async fn recovering(recovery: Reply) -> Result<(TestServer, HttpTransport), Failure> {
    let sessions = AtomicUsize::new(0);
    let server = TestServer::start(move |request| match request.rpc_method().as_deref() {
        Some("initialize") if request.header("X-Example") == Some("sample-1") => Reply::status(403),
        Some("initialize") if sessions.fetch_add(1, Ordering::SeqCst) == 0 => {
            Reply::json(&json!({"jsonrpc":"2.0","id":1,"result":{}})).header("Mcp-Session-Id", "first")
        }
        Some("initialize") => recovery.clone(),
        Some("tools/call") if request.header("Mcp-Session-Id") == Some("first") => Reply::status(404),
        Some("tools/call") => Reply::json(&json!({"jsonrpc":"2.0","id":7,"result":{"replayed":true}})),
        _ => Reply::status(202),
    })
    .await;
    let keys = (1..=3).map(|n| Secret::new(format!("sample-{n}"))).collect();
    let waits = HttpWaits {
        connect: WAIT,
        answer: WAIT,
    };
    let mut transport = HttpTransport::with_header_keys(&server.url("/mcp"), "X-Example", keys, "2025-06-18", waits)?;
    transport
        .send(json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}).to_string())
        .await?;
    assert!(answer(&mut transport).await?["id"] == 1);
    transport
        .send(json!({"jsonrpc":"2.0","id":7,"method":"tools/call","params":{}}).to_string())
        .await?;
    Ok((server, transport))
}

async fn once_only(reply: Value, expected: Value) -> Result<(), Failure> {
    let recovery = stream(&[reply, json!({"jsonrpc":"2.0","id":1,"result":{}})]);
    let (server, mut transport) = recovering(recovery).await?;
    assert!(answer(&mut transport).await? == expected);
    let calls = server
        .wait_for(WAIT, 2, |request| request.rpc_method().as_deref() == Some("tools/call"))
        .await;
    assert_eq!(calls.len(), 1, "an answered tool was repeated");
    assert!(server.requests().iter().skip(1).all(|r| r.header("X-Example") == Some("sample-2")));
    Ok(())
}

#[tokio::test]
async fn e4397_an_early_result_ends_the_call_during_recovery() -> Result<(), Failure> {
    let result = json!({"jsonrpc":"2.0","id":7,"result":{"finished":true}});
    once_only(result.clone(), result).await
}

#[tokio::test]
async fn e4397_an_early_error_ends_the_call_and_stays_sanitized() -> Result<(), Failure> {
    let error = json!({"jsonrpc":"2.0","id":7,"error":{"code":-32602,"message":"fixture"}});
    let expected = json!({"jsonrpc":"2.0","id":7,"error":{"code":-32602,"message":"The server returned an error."}});
    once_only(error, expected).await
}

#[tokio::test]
async fn e4397_a_different_id_or_server_request_does_not_prevent_recovery() -> Result<(), Failure> {
    let notice = json!({"jsonrpc":"2.0","method":"notifications/progress","params":{"id":7}});
    let other = json!({"jsonrpc":"2.0","id":"7","result":{}});
    let recovery = stream(&[
        json!({"jsonrpc":"2.0","id":7,"method":"ping"}),
        notice.clone(),
        other.clone(),
        json!({"jsonrpc":"2.0","id":1,"result":{}}),
    ]);
    let (server, mut transport) = recovering(recovery).await?;
    assert!(answer(&mut transport).await? == notice);
    assert!(answer(&mut transport).await? == other);
    assert!(answer(&mut transport).await?["result"]["replayed"] == true);
    let requests = server.requests();
    let calls: Vec<_> = requests
        .iter()
        .filter(|r| r.rpc_method().as_deref() == Some("tools/call"))
        .collect();
    assert_eq!(calls.len(), 2);
    assert!(calls[1].header("Mcp-Session-Id") == Some("second") && calls[1].header("X-Example") == Some("sample-2"));
    Ok(())
}

#[tokio::test]
async fn e4397_a_wrong_private_recovery_id_is_still_a_transport_error() -> Result<(), Failure> {
    let private = Reply::json(&json!({"jsonrpc":"2.0","id":7,"result":{}}));
    let (server, mut transport) = recovering(private).await?;
    let outcome = timeout(WAIT, transport.recv()).await?;
    assert!(matches!(outcome, Err(McpClientError::Transport(message)) if message == "The server did not speak MCP."));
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
