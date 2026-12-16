//! The accepted MCP header stays pinned across session recovery.

#[path = "support/http_server.rs"]
mod http_server;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use bastion_agent::mcp_client::{McpClientError, McpTransport};
use bastion_core::Secret;
use bastion_net::mcp_http::{HttpError, HttpTransport, HttpWaits};
use http_server::{Reply, TestServer, sse_event};
use serde_json::{Value, json};

const NAME: &str = "X-Example";
const WAIT: Duration = Duration::from_secs(3);

async fn exchange(transport: &mut HttpTransport, method: &str, id: &Value) -> Result<Option<String>, McpClientError> {
    let request = json!({"jsonrpc":"2.0", "method":method, "id":id, "params":{}});
    transport.send(request.to_string()).await?;
    tokio::time::timeout(WAIT + WAIT, transport.recv())
        .await
        .map_err(|_| McpClientError::Timeout)?
}

async fn check_recovery(id: Value, recovery: Reply, confirmed: bool) -> Result<(), HttpError> {
    let first = Reply::json(&json!({"jsonrpc":"2.0", "id":id, "result":{}})).header("Mcp-Session-Id", "first");
    let starts = AtomicUsize::new(0);
    let calls = AtomicUsize::new(0);
    let server = TestServer::start(move |r| match r.rpc_method().as_deref() {
        Some("initialize") if r.header(NAME) == Some("sample-1") => Reply::status(403),
        Some("initialize") if starts.fetch_add(1, Ordering::SeqCst) == 0 => first.clone(),
        Some("initialize") => recovery.clone(),
        Some("tools/call") if calls.fetch_add(1, Ordering::SeqCst) == 0 => Reply::status(404),
        Some("tools/call") => Reply::json(&json!({"jsonrpc":"2.0", "id":7, "result":{}})),
        _ => Reply::status(400),
    })
    .await;
    let keys = (1..=3).map(|i| Secret::new(format!("sample-{i}"))).collect();
    let waits = HttpWaits {
        connect: WAIT,
        answer: WAIT,
    };
    let mut transport = HttpTransport::with_header_keys(&server.url("/mcp"), NAME, keys, "2025-06-18", waits)?;
    assert!(matches!(exchange(&mut transport, "initialize", &id).await, Ok(Some(_))));
    let outcome = exchange(&mut transport, "tools/call", &json!(7)).await;

    let requests = server.requests();
    let sent = requests.iter().filter(|r| r.rpc_method().as_deref() == Some("tools/call")).count();
    assert_eq!(sent, if confirmed { 2 } else { 1 });
    assert_eq!(requests.len(), 3 + sent);
    assert!(requests[0].header(NAME) == Some("sample-1"));
    assert!(requests[1..].iter().all(|r| r.header(NAME) == Some("sample-2")));
    assert!(requests[2].header("Mcp-Session-Id") == Some("first"));
    assert!(requests[3].header("Mcp-Session-Id").is_none());
    if confirmed {
        assert!(requests[4].header("Mcp-Session-Id") == Some("second"));
        assert!(matches!(outcome, Ok(Some(_))));
    } else {
        assert!(matches!(outcome, Err(McpClientError::Transport(message)) if message == "The server did not speak MCP."));
    }
    Ok(())
}

#[tokio::test]
async fn e4380_recovery_error_or_missing_reply_never_replays_a_tool() -> Result<(), HttpError> {
    let error = json!({"jsonrpc":"2.0","id":1,"error":{"code":401,"message":"fixture"}});
    for reply in [
        Reply::json(&error),
        Reply::sse().piece(Duration::ZERO, sse_event(None, &error.to_string())),
        Reply::status(202),
        Reply::sse(),
        Reply::json(&json!({"jsonrpc":"2.0","method":"notifications/tools/list_changed"})),
    ] {
        check_recovery(json!(1), reply, false).await?;
    }
    Ok(())
}

#[tokio::test]
async fn e4380_recovery_must_be_an_unambiguous_matching_success() -> Result<(), HttpError> {
    for body in [
        r#"{"jsonrpc":"2.0","id":2,"result":{}}"#,
        r#"{"jsonrpc":"2.0","id":"1","result":{}}"#,
        r#"{"jsonrpc":"1.0","id":1,"result":{}}"#,
        r#"{"jsonrpc":"2.0","result":{}}"#,
        r#"{"jsonrpc":"2.0","id":1}"#,
        r#"{"jsonrpc":"2.0","id":1,"result":[]}"#,
        r#"{"jsonrpc":"2.0","id":1,"result":{},"error":{"code":401}}"#,
        r#"{"jsonrpc":"2.0","id":2,"id":1,"result":{}}"#,
        r#"{"jsonrpc":"2.0","id":1,"result":null,"result":{}}"#,
        r#"["2.0",1,{}]"#,
    ] {
        check_recovery(json!(1), Reply::bytes(200, "application/json", body.as_bytes().to_vec()), false).await?;
    }
    Ok(())
}

#[tokio::test]
async fn e4380_successful_json_and_sse_recovery_replay_once_on_the_accepted_key() -> Result<(), HttpError> {
    for id in [json!(1), json!("start")] {
        let result = json!({"jsonrpc":"2.0","id":id,"result":{"capabilities":{}}});
        let stream = Reply::sse().piece(Duration::ZERO, sse_event(None, &result.to_string()));
        for reply in [Reply::json(&result), stream] {
            check_recovery(id.clone(), reply.header("Mcp-Session-Id", "second"), true).await?;
        }
    }
    Ok(())
}
