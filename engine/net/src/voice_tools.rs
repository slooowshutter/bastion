//! Part 23 (CONTRACTS-23.md section 4). The tools of the voice agent, served
//! to its brain (Claude Code) as an MCP server over HTTP on this Mac.
//!
//! One server for each part of a talk, on `127.0.0.1` at a port of the
//! system's choice, behind a bearer token of its own: no other process of
//! the Mac can call a tool of the talk. A call goes to the part through a
//! channel and is answered when the part answers it, so the tools keep
//! running in the talk as they did for ElevenLabs (`talk.rs`).
//!
//! MCP over HTTP, as Claude Code speaks it: each JSON-RPC message is one
//! `POST`, answered with one JSON message; a notification gets `202`. No
//! stream is opened (`GET` is `405`). Nothing here logs an argument or an
//! answer of a tool.

use std::convert::Infallible;
use std::net::SocketAddr;
use std::sync::Arc;

use bastion_core::limits::{HANDSHAKE_TIMEOUT, MCP_MESSAGE_MAX_BYTES};
use bytes::Bytes;
use http_body_util::{BodyExt, Full, Limited};
use hyper::body::Incoming;
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::{TokioIo, TokioTimer};
use serde_json::{Map, Value, json};
use subtle::ConstantTimeEq;
use tokio::net::TcpListener;
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;

/// One tool as the brain sees it.
#[derive(Debug, Clone)]
pub struct ToolSpec {
    pub name: String,
    pub description: String,
    /// A JSON Schema of an object.
    pub input_schema: Value,
}

/// A call of a tool, waiting for its answer.
pub struct ToolCall {
    pub name: String,
    pub arguments: Map<String, Value>,
    /// The answer: its text, and whether it is an error.
    pub answer: oneshot::Sender<(String, bool)>,
}

/// The running server. It stops when this drops.
pub struct ToolServer {
    /// `http://127.0.0.1:<port>/mcp`.
    pub url: String,
    /// The bearer token that each request must carry.
    pub token: String,
    task: JoinHandle<()>,
}

impl Drop for ToolServer {
    fn drop(&mut self) {
        self.task.abort();
    }
}

struct Shared {
    tools: Vec<ToolSpec>,
    token: String,
    calls: mpsc::UnboundedSender<ToolCall>,
}

/// Starts the server of `tools`. Each call comes on the receiver.
pub async fn serve(tools: Vec<ToolSpec>) -> std::io::Result<(ToolServer, mpsc::UnboundedReceiver<ToolCall>)> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let address: SocketAddr = listener.local_addr()?;
    let token = hex::encode(rand::random::<[u8; 32]>());
    let (calls, received) = mpsc::unbounded_channel();
    let shared = Arc::new(Shared {
        tools,
        token: token.clone(),
        calls,
    });
    let task = tokio::spawn(async move {
        loop {
            let (stream, _) = match listener.accept().await {
                Ok(accepted) => accepted,
                Err(error) => {
                    tracing::warn!(%error, "the tool server of a talk did not take a connection");
                    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
                    continue;
                }
            };
            let shared = shared.clone();
            tokio::spawn(async move {
                let service = hyper::service::service_fn(move |request| handle(shared.clone(), request));
                let served = hyper::server::conn::http1::Builder::new()
                    .timer(TokioTimer::new())
                    .header_read_timeout(HANDSHAKE_TIMEOUT)
                    .serve_connection(TokioIo::new(stream), service)
                    .await;
                if let Err(error) = served {
                    tracing::debug!(%error, "a connection of the tool server of a talk ended with an error");
                }
            });
        }
    });
    let server = ToolServer {
        url: format!("http://{address}/mcp"),
        token,
        task,
    };
    Ok((server, received))
}

async fn handle(shared: Arc<Shared>, request: Request<Incoming>) -> Result<Response<Full<Bytes>>, Infallible> {
    let answer = |status: StatusCode, body: Option<Value>| {
        let mut response = Response::builder().status(status);
        if body.is_some() {
            response = response.header("content-type", "application/json");
        }
        let bytes = body.map(|body| Bytes::from(body.to_string())).unwrap_or_default();
        Ok(response.body(Full::new(bytes)).unwrap_or_default())
    };
    let given = request
        .headers()
        .get("authorization")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "))
        .unwrap_or("");
    if !bool::from(given.as_bytes().ct_eq(shared.token.as_bytes())) {
        return answer(StatusCode::UNAUTHORIZED, None);
    }
    if request.uri().path() != "/mcp" {
        return answer(StatusCode::NOT_FOUND, None);
    }
    if request.method() != Method::POST {
        // No stream of messages from the server: the brain needs none.
        return answer(StatusCode::METHOD_NOT_ALLOWED, None);
    }
    let body = match Limited::new(request.into_body(), MCP_MESSAGE_MAX_BYTES).collect().await {
        Ok(body) => body.to_bytes(),
        Err(_) => return answer(StatusCode::PAYLOAD_TOO_LARGE, None),
    };
    let Ok(message) = serde_json::from_slice::<Value>(&body) else {
        return answer(StatusCode::OK, Some(rpc_error(Value::Null, -32700, "not JSON")));
    };
    // A notification (no `id`) needs no answer.
    let Some(id) = message.get("id").cloned() else {
        return answer(StatusCode::ACCEPTED, None);
    };
    let method = message.get("method").and_then(Value::as_str).unwrap_or("");
    let params = message.get("params").cloned().unwrap_or(Value::Null);
    let result = match method {
        "initialize" => {
            let version = params.get("protocolVersion").and_then(Value::as_str).unwrap_or("2025-06-18");
            json!({
                "protocolVersion": version,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "bastion-voice", "version": env!("CARGO_PKG_VERSION")},
            })
        }
        "ping" => json!({}),
        "tools/list" => json!({
            "tools": shared.tools.iter().map(|tool| json!({
                "name": tool.name,
                "description": tool.description,
                "inputSchema": tool.input_schema,
            })).collect::<Vec<_>>(),
        }),
        "tools/call" => {
            let name = params.get("name").and_then(Value::as_str).unwrap_or("").to_string();
            if !shared.tools.iter().any(|tool| tool.name == name) {
                return answer(StatusCode::OK, Some(rpc_error(id, -32602, &format!("no tool named {name}"))));
            }
            let arguments = params.get("arguments").and_then(Value::as_object).cloned().unwrap_or_default();
            let (sender, reply) = oneshot::channel();
            let sent = shared.calls.send(ToolCall {
                name,
                arguments,
                answer: sender,
            });
            let (text, is_error) = match sent {
                Err(_) => ("The talk has ended.".to_string(), true),
                Ok(()) => reply.await.unwrap_or_else(|_| ("The talk has ended.".to_string(), true)),
            };
            json!({"content": [{"type": "text", "text": text}], "isError": is_error})
        }
        _ => return answer(StatusCode::OK, Some(rpc_error(id, -32601, "no such method"))),
    };
    answer(StatusCode::OK, Some(json!({"jsonrpc": "2.0", "id": id, "result": result})))
}

fn rpc_error(id: Value, code: i64, message: &str) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mcp_http::{self, HttpWaits};
    use std::time::Duration;

    async fn post(server: &ToolServer, token: &str, body: Value) -> (u16, Value) {
        let auth = format!("Bearer {token}");
        let headers = [("authorization", auth.as_str()), ("content-type", "application/json")];
        let waits = HttpWaits {
            connect: Duration::from_secs(5),
            answer: Duration::from_secs(5),
        };
        let answer = mcp_http::request(
            "POST",
            &server.url,
            &headers,
            Some(body.to_string().into_bytes()),
            100_000,
            waits,
            true,
        )
        .await
        .expect("an answer");
        (answer.status, serde_json::from_slice(&answer.body).unwrap_or(Value::Null))
    }

    #[tokio::test]
    async fn e2302_a_call_reaches_the_talk_and_its_answer_comes_back() {
        let spec = ToolSpec {
            name: "save_idea".into(),
            description: "Saves an idea.".into(),
            input_schema: json!({"type": "object", "properties": {"title": {"type": "string"}}}),
        };
        let (server, mut calls) = serve(vec![spec]).await.expect("serves");
        let token = server.token.clone();
        // A wrong token is refused before anything else.
        let (status, _) = post(&server, "wrong", json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})).await;
        assert_eq!(status, 401);
        let (status, list) = post(&server, &token, json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})).await;
        assert_eq!(status, 200);
        assert_eq!(list["result"]["tools"][0]["name"], "save_idea");
        let talk = tokio::spawn(async move {
            let call = calls.recv().await.expect("a call");
            assert_eq!(call.name, "save_idea");
            assert_eq!(call.arguments["title"], "Walk app");
            let _ = call.answer.send(("Saved.".into(), false));
        });
        let call =
            json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "save_idea", "arguments": {"title": "Walk app"}}});
        let (status, answered) = post(&server, &token, call).await;
        assert_eq!(status, 200);
        assert_eq!(answered["result"]["content"][0]["text"], "Saved.");
        assert_eq!(answered["result"]["isError"], false);
        talk.await.expect("the talk side ran");
        // An unknown tool is an error of the call.
        let unknown = json!({"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "rm", "arguments": {}}});
        let (_, refused) = post(&server, &token, unknown).await;
        assert_eq!(refused["error"]["code"], -32602);
    }
}
