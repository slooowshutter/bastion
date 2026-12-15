//! A held recovery response can arrive after the caller has gone away.

use std::time::Duration;

use axum::body::Bytes;
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::post;
use bastion_agent::mcp_client::{McpClientError, McpTransport};
use bastion_core::Secret;
use bastion_net::mcp_http::{HttpTransport, HttpWaits};
use serde_json::{Value, json};
use tokio::sync::{mpsc, oneshot};
use tokio::time::timeout;

const WAIT: Duration = Duration::from_secs(3);
type Failure = Box<dyn std::error::Error>;

struct Post {
    message: Value,
    slot: usize,
    session: Option<String>,
    reply: oneshot::Sender<Response>,
}

// Only the test releases a response. A notification can arrive while initialize is held.
async fn capture(State(posts): State<mpsc::UnboundedSender<Post>>, headers: HeaderMap, body: Bytes) -> Response {
    let (reply, answer) = oneshot::channel();
    let slot = match headers.get("x-example").and_then(|v| v.to_str().ok()) {
        Some("sample-1") => 1,
        Some("sample-2") => 2,
        _ => 0,
    };
    let session = headers.get("mcp-session-id").and_then(|v| v.to_str().ok()).map(str::to_owned);
    let message = serde_json::from_slice(&body).unwrap_or(Value::Null);
    if posts
        .send(Post {
            message,
            slot,
            session,
            reply,
        })
        .is_err()
    {
        return StatusCode::SERVICE_UNAVAILABLE.into_response();
    }
    answer.await.unwrap_or_else(|_| StatusCode::SERVICE_UNAVAILABLE.into_response())
}

struct Server {
    posts: mpsc::UnboundedReceiver<Post>,
    task: tokio::task::JoinHandle<std::io::Result<()>>,
}

impl Drop for Server {
    fn drop(&mut self) {
        self.task.abort();
    }
}

fn success(id: &Value, session: &str) -> Response {
    let body = json!({"jsonrpc":"2.0","id":id,"result":{}}).to_string();
    ([("content-type", "application/json"), ("mcp-session-id", session)], body).into_response()
}

fn call(id: &Value) -> String {
    json!({"jsonrpc":"2.0","id":id,"method":"tools/call","params":{}}).to_string()
}

impl Server {
    async fn next(&mut self, method: &str, slot: usize) -> Result<Post, Failure> {
        let post = timeout(WAIT, self.posts.recv()).await?.ok_or("fixture ended")?;
        assert!(post.message["method"] == method && post.slot == slot);
        Ok(post)
    }

    async fn cancel(&mut self, transport: &mut HttpTransport, id: &Value) -> Result<(), Failure> {
        let notice = json!({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":id}});
        transport.send(notice.to_string()).await?;
        let post = self.next("notifications/cancelled", 2).await?;
        assert!(post.message["params"]["requestId"] == *id);
        post.reply
            .send(StatusCode::ACCEPTED.into_response())
            .map_err(|_| "lost notification")?;
        Ok(())
    }

    async fn no_replay(&mut self) {
        assert!(timeout(WAIT, self.posts.recv()).await.is_err(), "unexpected POST after recovery");
    }
}

async fn recovering(id: &Value) -> Result<(Server, HttpTransport, oneshot::Sender<Response>), Failure> {
    let socket = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let url = format!("http://{}/mcp", socket.local_addr()?);
    let (sender, posts) = mpsc::unbounded_channel();
    let app = axum::Router::new().route("/mcp", post(capture)).with_state(sender);
    let task = tokio::spawn(async move { axum::serve(socket, app).await });
    let mut server = Server { posts, task };
    let keys = (1..=3).map(|i| Secret::new(format!("sample-{i}"))).collect();
    let waits = HttpWaits {
        connect: WAIT,
        answer: WAIT,
    };
    let mut transport = HttpTransport::with_header_keys(&url, "x-example", keys, "2025-06-18", waits)?;
    let init = json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}});
    transport.send(init.to_string()).await?;
    let refused = server.next("initialize", 1).await?;
    refused
        .reply
        .send(StatusCode::FORBIDDEN.into_response())
        .map_err(|_| "lost refusal")?;
    let start = server.next("initialize", 2).await?;
    start.reply.send(success(&json!(1), "first")).map_err(|_| "lost handshake")?;
    assert!(timeout(WAIT, transport.recv()).await??.is_some());
    transport.send(call(id)).await?;
    let tool = server.next("tools/call", 2).await?;
    assert!(tool.session.as_deref() == Some("first") && tool.message["id"] == *id);
    tool.reply.send(StatusCode::NOT_FOUND.into_response()).map_err(|_| "lost session")?;
    let recovery = server.next("initialize", 2).await?;
    assert!(recovery.message == init && recovery.session.is_none());
    Ok((server, transport, recovery.reply))
}

#[tokio::test]
async fn e4390_cancelling_a_tool_during_recovery_preserves_an_unrelated_call() -> Result<(), Failure> {
    let (mut server, mut transport, recovery) = recovering(&json!(7)).await?;
    transport.send(call(&json!("7"))).await?;
    let other = server.next("tools/call", 2).await?;
    server.cancel(&mut transport, &json!(7)).await?;
    recovery.send(success(&json!(1), "second")).map_err(|_| "lost recovery")?;
    other.reply.send(success(&json!("7"), "other")).map_err(|_| "lost other call")?;
    let answer = timeout(WAIT, transport.recv()).await??.ok_or("missing concurrent answer")?;
    assert!(serde_json::from_str::<Value>(&answer)?["id"] == "7");
    server.no_replay().await;
    Ok(())
}

#[tokio::test]
async fn e4390_dropping_the_reader_during_recovery_prevents_a_replay() -> Result<(), Failure> {
    let (mut server, transport, recovery) = recovering(&json!("work")).await?;
    drop(transport);
    recovery.send(success(&json!(1), "second")).map_err(|_| "lost recovery")?;
    server.no_replay().await;
    Ok(())
}

#[tokio::test]
async fn e4390_cancelled_recovery_error_cannot_end_another_call() -> Result<(), Failure> {
    let (mut server, mut transport, recovery) = recovering(&json!(7)).await?;
    transport.send(call(&json!(8))).await?;
    let other = server.next("tools/call", 2).await?;
    server.cancel(&mut transport, &json!(7)).await?;
    recovery
        .send(StatusCode::SERVICE_UNAVAILABLE.into_response())
        .map_err(|_| "lost recovery")?;
    other.reply.send(success(&json!(8), "other")).map_err(|_| "lost other call")?;
    let answer = timeout(WAIT, transport.recv()).await??.ok_or("missing concurrent answer")?;
    assert!(serde_json::from_str::<Value>(&answer)?["id"] == 8);
    // A transport error on the shared reader ends every in-flight request.
    assert!(
        timeout(WAIT, transport.recv()).await.is_err(),
        "stale recovery reached the shared reader"
    );
    Ok(())
}

#[tokio::test]
async fn e4390_cancelling_a_different_id_does_not_poison_the_next_request() -> Result<(), Failure> {
    let (mut server, mut transport, recovery) = recovering(&json!("7")).await?;
    server.cancel(&mut transport, &json!(7)).await?;
    recovery.send(success(&json!(1), "second")).map_err(|_| "lost recovery")?;
    let replay = server.next("tools/call", 2).await?;
    assert!(replay.message["id"] == "7" && replay.session.as_deref() == Some("second"));
    replay.reply.send(success(&json!("7"), "second")).map_err(|_| "lost replay")?;
    assert!(timeout(WAIT, transport.recv()).await??.is_some());
    server.cancel(&mut transport, &json!("7")).await?;
    transport.send(call(&json!("7"))).await?;
    let fresh = server.next("tools/call", 2).await?;
    assert!(fresh.message["id"] == "7" && fresh.session.as_deref() == Some("second"));
    fresh
        .reply
        .send(StatusCode::NOT_FOUND.into_response())
        .map_err(|_| "lost new call")?;
    let recovery = server.next("initialize", 2).await?;
    recovery.reply.send(success(&json!(1), "third")).map_err(|_| "lost new recovery")?;
    let replay = server.next("tools/call", 2).await?;
    assert!(replay.message["id"] == "7" && replay.session.as_deref() == Some("third"));
    replay.reply.send(success(&json!("7"), "third")).map_err(|_| "lost new replay")?;
    assert!(timeout(WAIT, transport.recv()).await??.is_some());
    Ok(())
}

#[tokio::test]
async fn e4390_invalid_utf8_inside_a_recovery_result_is_not_success() -> Result<(), Failure> {
    let broken = b"{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"name\":\"\xff\"}}";
    for (kind, bytes) in [
        ("application/json", broken.to_vec()),
        ("text/event-stream", [b"data: ".as_slice(), broken.as_slice(), b"\n\n"].concat()),
    ] {
        let (mut server, mut transport, recovery) = recovering(&json!(7)).await?;
        let answer = ([("content-type", kind)], bytes).into_response();
        recovery.send(answer).map_err(|_| "lost malformed reply")?;
        tokio::select! {
            result = timeout(WAIT, transport.recv()) => {
                assert!(matches!(result?, Err(McpClientError::Transport(message)) if message == "The server did not speak MCP."));
            }
            _ = server.posts.recv() => panic!("malformed response replayed a tool"),
        }
    }
    Ok(())
}
