//! Card E410: the server manager and the six server commands
//! (CONTRACTS-4.md sections 2, 6, 7.2, 7.3, 8, 16.1, 17, 18), through
//! `Upper::execute_from` of an engine started with `start_with_waits`. The
//! stdio servers are `mcp_echo.py` (or a small script of a test); the HTTP
//! servers are `support::http` on `127.0.0.1:0`.

mod common;
mod support;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use bastion_core::limits::{
    AGENT_STDERR_LINE_MAX, MCP_COMMAND_ARG_MAX_BYTES, MCP_COMMAND_ARGS_MAX, MCP_ENV_MAX, MCP_ENV_NAME_MAX, MCP_HEADER_NAME_MAX,
    MCP_SERVER_NAME_MAX, MCP_SERVERS_MAX, MCP_STDERR_LOG_BYTES, MCP_URL_MAX_BYTES, SECRET_MAX_BYTES,
};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event as HostEvent;
use bastion_protocol::pb::{ErrorCode, McpAuth, McpServerState as State, McpTransport, ToolState};
use bastion_term::registry::HostSubscription;
use bastion_work::engine::Waits;
use bastion_work::mcp_servers::Retry;
use serde_json::{Value, json};
use support::http::{HttpServer, Reply, Request, mcp_handler};
use support::{MCP_ECHO, P4World, PATIENCE, mcp, result_text, short_waits, tools_call};

/// The fixed text of 7.3.
const CORRUPT: &str = "The secrets file of the engine does not parse. Run `bastion doctor` on the host.";

async fn upsert(w: &P4World, server: &pb::McpServer) -> Result<pb::McpServer, pb::Error> {
    let body = Body::UpsertMcpServer(pb::UpsertMcpServer {
        server: Some(server.clone()),
    });
    match w.run(body).await {
        Ok(Outcome::McpServer(server)) => Ok(server),
        Ok(other) => panic!("upsert_mcp_server: {other:?}"),
        Err(error) => Err(error),
    }
}

async fn upsert_refused(w: &P4World, server: &pb::McpServer) -> pb::Error {
    match upsert(w, server).await {
        Ok(made) => panic!("upsert_mcp_server took {made:?}"),
        Err(error) => error,
    }
}

async fn secret(w: &P4World, server_id: &str, slot: &str, value: &str) -> Result<Outcome, pb::Error> {
    let body = Body::SetMcpSecret(pb::SetMcpSecret {
        server_id: server_id.to_string(),
        slot: slot.to_string(),
        value: value.to_string(),
        seen_target: String::new(),
    });
    w.run(body).await
}

async fn reconnect(w: &P4World, server_id: &str) -> Result<Outcome, pb::Error> {
    let body = Body::ReconnectMcpServer(pb::ReconnectMcpServer {
        server_id: server_id.to_string(),
    });
    w.run(body).await
}

/// A stdio server that runs `mcp_echo.py` with `args`.
fn echo(name: &str, env_names: &[&str], args: &[&str]) -> pb::McpServer {
    P4World::echo_server(name, env_names, args)
}

/// A stdio server that runs `program` with `args`.
fn program(name: &str, command: &[&str]) -> pb::McpServer {
    pb::McpServer {
        command: command.iter().map(|arg| arg.to_string()).collect(),
        ..echo(name, &[], &[])
    }
}

/// An HTTP server entry.
fn http(name: &str, url: &str, auth: McpAuth, header_name: &str) -> pb::McpServer {
    pb::McpServer {
        server_id: new_id(),
        name: name.to_string(),
        transport: McpTransport::Http as i32,
        url: url.to_string(),
        auth: auth as i32,
        header_name: header_name.to_string(),
        enabled: true,
        ..Default::default()
    }
}

/// Adds `server` and waits until it is READY.
async fn ready(w: &P4World, server: pb::McpServer) -> pb::McpServer {
    let made = w.upsert_server(server).await;
    w.wait_server(&made.server_id, State::Ready).await
}

/// A path under the temp root of the world, as text.
fn file(w: &P4World, name: &str) -> String {
    w.top.join(name).to_str().expect("UTF-8").to_string()
}

/// Waits until `file` exists, and reads it as JSON.
async fn json_file(path: &str) -> Value {
    let deadline = Instant::now() + PATIENCE;
    loop {
        if let Ok(text) = std::fs::read_to_string(path)
            && let Ok(value) = serde_json::from_str(&text)
        {
            return value;
        }
        assert!(Instant::now() < deadline, "{path} never came");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// The lines that `mcp_echo.py --log` wrote, as JSON.
fn logged(path: &str) -> Vec<Value> {
    std::fs::read_to_string(path)
        .unwrap_or_default()
        .lines()
        .filter_map(|line| serde_json::from_str(line).ok())
        .collect()
}

fn count(path: &str, method: &str) -> usize {
    logged(path).iter().filter(|line| line["method"] == method).count()
}

fn folder(w: &P4World, server_id: &str) -> PathBuf {
    w.root().join("state/mcp").join(server_id)
}

fn mode(path: &Path) -> u32 {
    std::fs::metadata(path).expect("metadata").permissions().mode() & 0o777
}

fn secrets_file(w: &P4World) -> String {
    std::fs::read_to_string(w.root().join("state/secrets/secrets.json")).unwrap_or_default()
}

/// A chat of the world and `hub:<hub>` ALWAYS for the organization, so a
/// call needs no card.
async fn chat_for(w: &P4World, hub: &str) -> String {
    let workspace = w.workspace("plain").await;
    w.set_tool(&w.organization(), "", &format!("hub:{hub}"), ToolState::Always).await;
    w.chat(&workspace.workspace_id).await.chat_id
}

/// One call of a hub tool; its text and `isError`.
async fn call(w: &P4World, chat_id: &str, hub: &str, arguments: Value) -> (String, bool) {
    let message = tools_call(json!(new_id()), hub, arguments);
    let reply = tokio::time::timeout(PATIENCE, w.hub(&mcp(), chat_id, &message))
        .await
        .expect("the call ended in time");
    result_text(&reply.expect("a reply"))
}

/// Waits until `check` holds.
async fn until(what: &str, check: impl Fn() -> bool) {
    let deadline = Instant::now() + PATIENCE;
    while !check() {
        assert!(Instant::now() < deadline, "{what}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// The next `mcp_server_upserted` of `server_id` that `pick` takes.
async fn next_server(host: &mut HostSubscription, server_id: &str, pick: impl Fn(&pb::McpServer) -> bool) -> pb::McpServer {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, host.events.recv()).await {
            Ok(Ok((_, HostEvent::McpServerUpserted(server)))) if server.server_id == server_id && pick(&server) => return server,
            Ok(Ok(_)) => {}
            Ok(Err(error)) => panic!("the host stream ended: {error}"),
            Err(_) => panic!("no such mcp_server_upserted for {server_id}"),
        }
    }
}

fn is_alive(pid: &str) -> bool {
    std::process::Command::new("kill")
        .args(["-0", pid])
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_stdio_server_ready_and_listed() {
    let w = P4World::new().await;
    let mut host = w.host();
    let organization_id = w.organization();
    let made = w.upsert_server(echo("echo", &[], &["--tools", "3"])).await;
    assert_eq!(made.state, State::Connecting as i32, "the answer comes before the connection");
    assert_eq!((made.name.as_str(), made.tool_count), ("echo", 0));
    assert!(made.created_ms > 0);
    let server = w.wait_server(&made.server_id, State::Ready).await;
    assert_eq!((server.tool_count, server.error.as_str()), (3, ""));
    let tools: Vec<_> = w
        .stored(|s| s.mcp_tools())
        .into_iter()
        .filter(|t| t.server_id == made.server_id)
        .collect();
    let names: Vec<(u32, &str, Option<&str>)> = tools.iter().map(|t| (t.position, t.tool.as_str(), t.hub_name.as_deref())).collect();
    assert_eq!(
        names,
        [
            (0, "echo", Some("echo__echo")),
            (1, "t1", Some("echo__t1")),
            (2, "t2", Some("echo__t2"))
        ]
    );
    assert!(!tools[0].read_only, "the hint of the server is kept");
    let changed = loop {
        match tokio::time::timeout(PATIENCE, host.events.recv()).await {
            Ok(Ok((_, HostEvent::ToolsChanged(changed)))) => break changed,
            Ok(Ok(_)) => {}
            other => panic!("no tools_changed: {other:?}"),
        }
    };
    assert_eq!((changed.organization_id, changed.workspace_id), (organization_id, String::new()));
    let folder = folder(&w, &made.server_id);
    assert_eq!(mode(&folder), 0o700);
    assert_eq!(mode(&folder.join("stderr.log")), 0o600);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_http_server_ready_and_listed() {
    let w = P4World::new().await;
    let site = HttpServer::start(mcp_handler("authorization", String::new(), false)).await;
    let server = ready(&w, http("site", &site.url("/mcp"), McpAuth::None, "")).await;
    assert_eq!(server.tool_count, 1);
    let posts: Vec<Request> = site.requests().into_iter().filter(|r| r.method == "POST").collect();
    assert_eq!(posts[0].rpc_method().as_deref(), Some("initialize"));
    assert_eq!(posts[0].header("mcp-protocol-version"), None, "not on initialize itself");
    assert_eq!(posts[0].json()["params"]["protocolVersion"], "2025-06-18");
    assert_eq!(posts[0].json()["params"]["clientInfo"]["name"], "bastion");
    for request in &posts {
        assert_eq!(request.path(), "/mcp");
        assert_eq!(request.header("content-type"), Some("application/json"));
        let accept = request.header("accept").unwrap_or_default();
        assert!(
            accept.contains("application/json") && accept.contains("text/event-stream"),
            "{accept}"
        );
    }
    for request in &posts[1..] {
        assert_eq!(request.header("mcp-protocol-version"), Some("2025-06-18"));
        assert_eq!(request.header("mcp-session-id"), Some("session-1"));
    }
    let methods: Vec<String> = posts.iter().filter_map(Request::rpc_method).collect();
    assert_eq!(methods[..3], ["initialize", "notifications/initialized", "tools/list"]);
    let chat_id = chat_for(&w, "site__echo").await;
    assert_eq!(
        call(&w, &chat_id, "site__echo", json!({ "expect": "x" })).await,
        ("ok".to_string(), false)
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_upsert_checks() {
    let w = P4World::new().await;
    // Off, so that nothing connects.
    let stdio = |name: &str| pb::McpServer {
        enabled: false,
        ..echo(name, &[], &[])
    };
    let web = |name: &str, url: &str| pb::McpServer {
        enabled: false,
        ..http(name, url, McpAuth::None, "")
    };
    let mut bad: Vec<(&str, pb::McpServer)> = Vec::new();
    // The name and the ID.
    bad.push(("empty name", stdio("")));
    bad.push(("long name", stdio(&"a".repeat(MCP_SERVER_NAME_MAX + 1))));
    for name in ["Echo", "1echo", "-echo", "e_cho", "e cho", "bastion"] {
        bad.push(("name", stdio(name)));
    }
    bad.push((
        "id",
        pb::McpServer {
            server_id: "not-an-id".into(),
            ..stdio("a")
        },
    ));
    bad.push((
        "upper id",
        pb::McpServer {
            server_id: new_id().to_uppercase(),
            ..stdio("a")
        },
    ));
    bad.push((
        "transport",
        pb::McpServer {
            transport: McpTransport::Unspecified as i32,
            ..stdio("a")
        },
    ));
    // A stdio server.
    bad.push((
        "no command",
        pb::McpServer {
            command: vec![],
            ..stdio("a")
        },
    ));
    bad.push((
        "empty program",
        pb::McpServer {
            command: vec![String::new(), "x".into()],
            ..stdio("a")
        },
    ));
    bad.push((
        "args",
        pb::McpServer {
            command: vec!["x".to_string(); MCP_COMMAND_ARGS_MAX + 1],
            ..stdio("a")
        },
    ));
    bad.push((
        "long arg",
        pb::McpServer {
            command: vec!["x".into(), "y".repeat(MCP_COMMAND_ARG_MAX_BYTES + 1)],
            ..stdio("a")
        },
    ));
    bad.push((
        "empty arg",
        pb::McpServer {
            command: vec!["x".into(), String::new()],
            ..stdio("a")
        },
    ));
    bad.push((
        "NUL",
        pb::McpServer {
            command: vec!["x".into(), "a\u{0}b".into()],
            ..stdio("a")
        },
    ));
    bad.push((
        "url on stdio",
        pb::McpServer {
            url: "https://example.com/mcp".into(),
            ..stdio("a")
        },
    ));
    bad.push((
        "auth on stdio",
        pb::McpServer {
            auth: McpAuth::Header as i32,
            header_name: "X-Key".into(),
            ..stdio("a")
        },
    ));
    let many: Vec<String> = (0..=MCP_ENV_MAX).map(|n| format!("V{n}")).collect();
    bad.push((
        "env count",
        pb::McpServer {
            env_names: many,
            ..stdio("a")
        },
    ));
    for name in ["lower", "1ABC", "A-B", "", &"A".repeat(MCP_ENV_NAME_MAX + 1)] {
        bad.push((
            "env name",
            pb::McpServer {
                env_names: vec![name.to_string()],
                ..stdio("a")
            },
        ));
    }
    bad.push((
        "env twice",
        pb::McpServer {
            env_names: vec!["A".into(), "A".into()],
            ..stdio("a")
        },
    ));
    // An HTTP server.
    let long_url = format!("https://example.com/{}", "p".repeat(MCP_URL_MAX_BYTES));
    for url in [
        "",
        "ftp://example.com/mcp",
        "http://example.com/mcp",
        "https://user:pw@example.com/mcp",
        "https://example.com/mcp#top",
        long_url.as_str(),
    ] {
        bad.push(("url", web("a", url)));
    }
    bad.push((
        "command on http",
        pb::McpServer {
            command: vec!["x".into()],
            ..web("a", "https://example.com/mcp")
        },
    ));
    bad.push((
        "env on http",
        pb::McpServer {
            env_names: vec!["A".into()],
            ..web("a", "https://example.com/mcp")
        },
    ));
    let header = |name: &str| pb::McpServer {
        auth: McpAuth::Header as i32,
        header_name: name.to_string(),
        ..web("a", "https://example.com/mcp")
    };
    for name in [
        "",
        "Host",
        "content-type",
        "Content-Length",
        "ACCEPT",
        "mcp-session-id",
        "MCP-Protocol-Version",
        "X Key",
        &"X".repeat(MCP_HEADER_NAME_MAX + 1),
    ] {
        bad.push(("header name", header(name)));
    }
    bad.push((
        "header name without HEADER",
        pb::McpServer {
            header_name: "X-Key".into(),
            ..web("a", "https://example.com/mcp")
        },
    ));
    for (what, server) in bad {
        let error = upsert_refused(&w, &server).await;
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{what}: {server:?}");
    }
    assert!(w.stored(|s| s.mcp_servers()).is_empty());
    // At each limit: taken.
    let mut good = vec![
        stdio(&format!("a{}", "b".repeat(MCP_SERVER_NAME_MAX - 1))),
        pb::McpServer {
            command: vec!["y".repeat(MCP_COMMAND_ARG_MAX_BYTES); MCP_COMMAND_ARGS_MAX],
            ..stdio("args")
        },
        pb::McpServer {
            env_names: (0..MCP_ENV_MAX).map(|n| format!("V_{n}")).collect(),
            ..stdio("env")
        },
        pb::McpServer {
            env_names: vec!["A".repeat(MCP_ENV_NAME_MAX)],
            ..stdio("env-name")
        },
        web(
            "long",
            &format!(
                "https://example.com/{}",
                "p".repeat(MCP_URL_MAX_BYTES - "https://example.com/".len())
            ),
        ),
        web("local", "http://localhost:1/mcp"),
        web("loop4", "http://127.0.0.1:1/mcp"),
        web("loop6", "http://[::1]:1/mcp"),
        pb::McpServer {
            name: "long-header".into(),
            ..header(&"X".repeat(MCP_HEADER_NAME_MAX))
        },
        header("X-Api-Key"),
    ];
    good.last_mut().expect("a server").name = "keyed".into();
    for server in &good {
        let made = upsert(&w, server).await.unwrap_or_else(|error| panic!("{server:?}: {error:?}"));
        assert_eq!(made.state, State::Off as i32);
    }
    // The name of another server, and a change of transport.
    let error = upsert_refused(&w, &stdio("local")).await;
    assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
    let moved = pb::McpServer {
        server_id: good[0].server_id.clone(),
        ..web("moved", "https://example.com/mcp")
    };
    let error = upsert_refused(&w, &moved).await;
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_servers_max() {
    let w = P4World::new().await;
    let mut first = None;
    for n in 0..MCP_SERVERS_MAX {
        let server = pb::McpServer {
            enabled: false,
            ..echo(&format!("s{n}"), &[], &[])
        };
        upsert(&w, &server).await.expect("under the limit");
        first.get_or_insert(server);
    }
    let error = upsert_refused(
        &w,
        &pb::McpServer {
            enabled: false,
            ..echo("more", &[], &[])
        },
    )
    .await;
    assert_eq!(error.code, ErrorCode::LimitExceeded as i32);
    // A server that is there may change.
    let first = first.expect("a server");
    upsert(
        &w,
        &pb::McpServer {
            name: "renamed".into(),
            ..first
        },
    )
    .await
    .expect("a change");
    assert_eq!(w.stored(|s| s.mcp_servers()).len(), MCP_SERVERS_MAX);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_secret_slot_and_size() {
    let w = P4World::new().await;
    let stdio = upsert(
        &w,
        &pb::McpServer {
            enabled: false,
            ..echo("local", &["TOKEN"], &[])
        },
    )
    .await
    .expect("stdio");
    let keyed = upsert(
        &w,
        &pb::McpServer {
            enabled: false,
            ..http("keyed", "https://example.com/mcp", McpAuth::Header, "X-Key")
        },
    )
    .await
    .expect("header");
    let oauth = upsert(
        &w,
        &pb::McpServer {
            enabled: false,
            ..http("login", "https://example.com/mcp", McpAuth::Oauth, "")
        },
    )
    .await
    .expect("oauth");
    let id = |server: &pb::McpServer| server.server_id.clone();
    let invalid = [
        (id(&stdio), "env:OTHER", "v".to_string()),
        (id(&stdio), "header", "v".to_string()),
        (id(&stdio), "oauth", String::new()),
        (id(&stdio), "env:TOKEN", "v".repeat(SECRET_MAX_BYTES + 1)),
        (id(&stdio), "env:TOKEN", "a\u{0}b".to_string()),
        (id(&stdio), "nothing", "v".to_string()),
        (id(&keyed), "env:TOKEN", "v".to_string()),
        (id(&keyed), "oauth-client", "v".to_string()),
        (id(&oauth), "oauth", "a token".to_string()),
        (id(&oauth), "oauth-client", "v".to_string()),
        (id(&oauth), "header", "v".to_string()),
    ];
    for (server_id, slot, value) in invalid {
        let error = secret(&w, &server_id, slot, &value).await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{slot} ({} bytes)", value.len());
        assert!(!error.message.contains(&value) || value.len() < 2, "the value is in the error");
    }
    let error = secret(&w, &new_id(), "header", "v").await.expect_err("no server");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    // Taken: at the limit, and the logout of an OAuth server.
    let mut host = w.host();
    let longest = "v".repeat(SECRET_MAX_BYTES);
    assert!(matches!(secret(&w, &id(&stdio), "env:TOKEN", &longest).await, Ok(Outcome::Done(_))));
    assert!(matches!(secret(&w, &id(&keyed), "header", "key").await, Ok(Outcome::Done(_))));
    assert!(matches!(secret(&w, &id(&oauth), "oauth", "").await, Ok(Outcome::Done(_))));
    let shown = next_server(&mut host, &stdio.server_id, |s| !s.secrets_set.is_empty()).await;
    assert_eq!(shown.secrets_set, ["env:TOKEN"]);
    assert!(secrets_file(&w).contains(&format!("{}/env:TOKEN", stdio.server_id)));
    // An empty value removes the slot.
    assert!(matches!(secret(&w, &id(&stdio), "env:TOKEN", "").await, Ok(Outcome::Done(_))));
    let shown = next_server(&mut host, &stdio.server_id, |s| s.secrets_set.is_empty()).await;
    assert!(shown.secrets_set.is_empty());
    assert!(!secrets_file(&w).contains(&format!("{}/env:TOKEN", stdio.server_id)));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_corrupt_secrets_refuse_writes() {
    let w = P4World::new().await;
    let folder = w.root().join("state/secrets");
    std::fs::create_dir_all(&folder).expect("folder");
    std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o700)).expect("mode");
    let path = folder.join("secrets.json");
    std::fs::write(&path, "{").expect("write");
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).expect("mode");
    let made = w.upsert_server(echo("echo", &["TOKEN"], &[])).await;
    let error = secret(&w, &made.server_id, "env:TOKEN", "value").await.expect_err("refused");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, CORRUPT)
    );
    assert_eq!(std::fs::read_to_string(&path).expect("read"), "{", "the file changed");
    let server = w.wait_server(&made.server_id, State::Failed).await;
    assert_eq!(server.error, "A secret is missing: env:TOKEN.");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_missing_secret_fails_without_retry() {
    let w = P4World::new().await;
    let argv = file(&w, "argv.json");
    let made = w.upsert_server(echo("echo", &["TOKEN"], &["--argv", &argv])).await;
    let server = w.wait_server(&made.server_id, State::Failed).await;
    assert_eq!(server.error, "A secret is missing: env:TOKEN.");
    // Several retry waits pass: no start, no other state.
    tokio::time::sleep(w.waits.mcp_retry_max * 2).await;
    assert!(!Path::new(&argv).exists(), "the program started");
    let now = w
        .host()
        .snapshot
        .mcp_servers
        .into_iter()
        .find(|s| s.server_id == made.server_id)
        .expect("in the snapshot");
    assert_eq!(
        (now.state, now.error.as_str()),
        (State::Failed as i32, "A secret is missing: env:TOKEN.")
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_set_secret_connects_again() {
    let w = P4World::new().await;
    let env = file(&w, "env.json");
    let made = w.upsert_server(echo("echo", &["TOKEN"], &["--env", &env])).await;
    w.wait_server(&made.server_id, State::Failed).await;
    let marker = new_id();
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", &marker).await,
        Ok(Outcome::Done(_))
    ));
    w.wait_server(&made.server_id, State::Ready).await;
    assert_eq!(json_file(&env).await["TOKEN"], marker);
    let chat_id = chat_for(&w, "echo__echo").await;
    assert_eq!(
        call(&w, &chat_id, "echo__echo", json!({ "expect": marker })).await,
        ("ok".to_string(), false)
    );
    // A new value counts at once: the server starts again with it.
    std::fs::remove_file(&env).expect("remove");
    let other = new_id();
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", &other).await,
        Ok(Outcome::Done(_))
    ));
    assert_eq!(json_file(&env).await["TOKEN"], other);
    w.wait_server(&made.server_id, State::Ready).await;
    assert_eq!(
        call(&w, &chat_id, "echo__echo", json!({ "expect": other })).await,
        ("ok".to_string(), false)
    );
    w.stop().await;
}

/// A stdio MCP server whose tool names are the JSON list in the file of its
/// first argument, read again at each `tools/list`.
const LISTED: &str = r#"import json, sys
names = sys.argv[1]
def send(m):
    sys.stdout.write(json.dumps(m) + "\n"); sys.stdout.flush()
for line in sys.stdin:
    r = json.loads(line)
    if "id" not in r:
        continue
    if r["method"] == "initialize":
        send({"jsonrpc": "2.0", "id": r["id"], "result": {"protocolVersion": "2025-06-18", "capabilities": {"tools": {}}, "serverInfo": {"name": "listed", "version": "1"}}})
    elif r["method"] == "tools/list":
        tools = [{"name": n, "description": n, "inputSchema": {"type": "object"}} for n in json.load(open(names))]
        send({"jsonrpc": "2.0", "id": r["id"], "result": {"tools": tools}})
    else:
        send({"jsonrpc": "2.0", "id": r["id"], "result": {}})
"#;

#[tokio::test(flavor = "multi_thread")]
async fn e410_server_exit_is_failed_and_retried() {
    let w = P4World::new().await;
    let log = file(&w, "echo.log");
    let made = ready(&w, echo("echo", &[], &["--exit-after", "1", "--log", &log])).await;
    let mut host = w.host();
    let chat_id = chat_for(&w, "echo__echo").await;
    assert!(!call(&w, &chat_id, "echo__echo", json!({ "expect": "x" })).await.1);
    let failed = next_server(&mut host, &made.server_id, |s| s.state == State::Failed as i32).await;
    assert_eq!(failed.error, "The server stopped.");
    // The retry of 6.4 rule 4 starts it again.
    next_server(&mut host, &made.server_id, |s| s.state == State::Ready as i32).await;
    assert!(count(&log, "initialize") >= 2, "no second start");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_retry_doubles_up_to_max() {
    let mut retry = Retry::new(Duration::from_millis(100), Duration::from_millis(800));
    let waits: Vec<u128> = (0..6).map(|_| retry.next().as_millis()).collect();
    assert_eq!(waits, [100, 200, 400, 800, 800, 800]);
    retry.reset();
    assert_eq!(retry.next(), Duration::from_millis(100));
    assert_eq!(retry.next(), Duration::from_millis(200));
    // A first wait above the last one: the last one holds.
    let mut odd = Retry::new(Duration::from_millis(300), Duration::from_millis(500));
    assert_eq!(
        (odd.next(), odd.next(), odd.next()),
        (Duration::from_millis(300), Duration::from_millis(500), Duration::from_millis(500))
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_connect_time_limit() {
    let waits = Waits {
        mcp_connect: Duration::from_millis(500),
        mcp_retry_first: Duration::from_secs(60),
        mcp_retry_max: Duration::from_secs(60),
        ..short_waits()
    };
    let w = P4World::with_waits(waits).await;
    let started = Instant::now();
    let made = w
        .upsert_server(program("mute", &["python3", "-c", "import time; time.sleep(60)"]))
        .await;
    let server = w.wait_server(&made.server_id, State::Failed).await;
    assert_eq!(server.error, "The server did not answer in time.");
    assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
    // An HTTP server that takes the connection and never answers.
    let deaf = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("a port");
    let url = format!("http://{}/mcp", deaf.local_addr().expect("address"));
    let made = w.upsert_server(http("deaf", &url, McpAuth::None, "")).await;
    let server = w.wait_server(&made.server_id, State::Failed).await;
    assert_eq!(server.error, "The server did not answer in time.");
    drop(deaf);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_off_stops_the_process() {
    let w = P4World::new().await;
    let pid_file = file(&w, "pid");
    let script = format!("echo $$ > '{pid_file}'; exec python3 '{MCP_ECHO}'");
    let made = ready(&w, program("echo", &["/bin/sh", "-c", &script])).await;
    let pid = std::fs::read_to_string(&pid_file).expect("the pid").trim().to_string();
    assert!(is_alive(&pid));
    let off = upsert(
        &w,
        &pb::McpServer {
            enabled: false,
            ..program("echo", &["/bin/sh", "-c", &script])
        }
        .with_id(&made.server_id),
    )
    .await
    .expect("off");
    assert_eq!(off.state, State::Off as i32);
    until("the process still runs", || !is_alive(&pid)).await;
    // Its tools stay; it does not connect again by itself.
    assert_eq!(w.stored(|s| s.mcp_tools()).len(), 1);
    let error = reconnect(&w, &made.server_id).await.expect_err("off");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    let error = reconnect(&w, &new_id()).await.expect_err("no server");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    w.stop().await;
}

/// A server that is switched off and on again at once starts its new process
/// only when the old one is gone (the module doc of `mcp_servers.rs`).
#[tokio::test(flavor = "multi_thread")]
async fn bug_off_then_on_waits_for_the_old_process() {
    let w = P4World::new().await;
    let pids = file(&w, "pids");
    let script = format!("echo $$ >> '{pids}'; python3 '{MCP_ECHO}'; sleep 3");
    let server = program("slow", &["/bin/sh", "-c", &script]);
    let made = ready(&w, server.clone()).await;
    let first = std::fs::read_to_string(&pids).expect("the pid").trim().to_string();
    for enabled in [false, true] {
        let step = pb::McpServer { enabled, ..server.clone() }.with_id(&made.server_id);
        upsert(&w, &step).await.expect("upserted");
    }
    until("the second process did not start", || {
        std::fs::read_to_string(&pids).is_ok_and(|text| text.lines().count() == 2)
    })
    .await;
    assert!(!is_alive(&first), "the new process started while the old one runs");
    w.stop().await;
}

/// `with_id` keeps the ID of a server that exists.
trait WithId {
    fn with_id(self, server_id: &str) -> Self;
}

impl WithId for pb::McpServer {
    fn with_id(self, server_id: &str) -> pb::McpServer {
        pb::McpServer {
            server_id: server_id.to_string(),
            ..self
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_remove_removes_tools_keys_secrets_and_folder() {
    let w = P4World::new().await;
    let made = w.upsert_server(echo("echo", &["TOKEN"], &[])).await;
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", "value-1").await,
        Ok(Outcome::Done(_))
    ));
    w.wait_server(&made.server_id, State::Ready).await;
    let workspace = w.workspace("plain").await;
    let organization_id = w.organization();
    w.set_tool(&organization_id, "", "hub:echo__echo", ToolState::Always).await;
    w.set_tool(&organization_id, &workspace.workspace_id, "server:echo", ToolState::Off)
        .await;
    w.set_tool(&organization_id, "", "hub:other__echo", ToolState::Off).await;
    let mut host = w.host();
    let remove = Body::RemoveMcpServer(pb::RemoveMcpServer {
        server_id: made.server_id.clone(),
    });
    assert!(matches!(w.run(remove.clone()).await, Ok(Outcome::Done(_))));
    let removed = loop {
        match tokio::time::timeout(PATIENCE, host.events.recv()).await {
            Ok(Ok((_, HostEvent::McpServerRemoved(removed)))) => break removed,
            Ok(Ok(_)) => {}
            other => panic!("no mcp_server_removed: {other:?}"),
        }
    };
    assert_eq!(removed.id, made.server_id);
    assert!(w.stored(|s| s.mcp_server(&made.server_id)).is_none());
    assert!(w.stored(|s| s.mcp_tools()).is_empty());
    let keys: Vec<String> = w.stored(|s| s.tool_states()).into_iter().map(|row| row.key).collect();
    assert_eq!(keys, ["hub:other__echo"], "only the keys of that server go");
    assert!(!secrets_file(&w).contains(&made.server_id));
    assert!(!folder(&w, &made.server_id).exists());
    let error = w.run(remove).await.expect_err("gone");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_rename_keeps_tools() {
    let w = P4World::new().await;
    let log = file(&w, "echo.log");
    let first = echo("echo", &[], &["--log", &log]);
    let made = ready(&w, first.clone()).await;
    let workspace = w.workspace("plain").await;
    let organization_id = w.organization();
    w.set_tool(&organization_id, "", "hub:echo__echo", ToolState::Always).await;
    w.set_tool(&organization_id, &workspace.workspace_id, "server:echo", ToolState::Off)
        .await;
    let renamed = upsert(
        &w,
        &pb::McpServer {
            name: "renamed".into(),
            ..first
        },
    )
    .await
    .expect("rename");
    assert_eq!(
        (renamed.name.as_str(), renamed.server_id.as_str()),
        ("renamed", made.server_id.as_str())
    );
    let names: Vec<Option<String>> = w.stored(|s| s.mcp_tools()).into_iter().map(|t| t.hub_name).collect();
    assert_eq!(names, [Some("renamed__echo".to_string())]);
    let mut keys: Vec<(String, String)> = w.stored(|s| s.tool_states()).into_iter().map(|row| (row.key, row.state)).collect();
    keys.sort();
    assert_eq!(
        keys,
        [
            ("hub:renamed__echo".to_string(), "always".to_string()),
            ("server:renamed".to_string(), "off".to_string())
        ]
    );
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(count(&log, "initialize"), 1, "a new name connects again");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_hub_names_stay_across_lists() {
    let w = P4World::new().await;
    let names = w.top.join("names.json");
    let script = w.top.join("listed.py");
    std::fs::write(&script, LISTED).expect("script");
    std::fs::write(&names, r#"["a.b", "a_b", "", "ok"]"#).expect("names");
    let made = ready(
        &w,
        program("srv", &["python3", script.to_str().expect("UTF-8"), names.to_str().expect("UTF-8")]),
    )
    .await;
    let hub_names = || -> Vec<(String, Option<String>)> {
        let mut rows: Vec<(String, Option<String>)> = w.stored(|s| s.mcp_tools()).into_iter().map(|t| (t.tool, t.hub_name)).collect();
        rows.sort();
        rows
    };
    let before = hub_names();
    let of = |rows: &[(String, Option<String>)], tool: &str| rows.iter().find(|(t, _)| t == tool).expect("a row").1.clone();
    assert_eq!(of(&before, "a.b").as_deref(), Some("srv__a_b"));
    let clashed = of(&before, "a_b").expect("a hub name");
    assert!(
        clashed.starts_with("srv__a_b_") && clashed.len() == "srv__a_b_".len() + 8,
        "{clashed}"
    );
    assert_eq!(of(&before, ""), None, "a tool with no name is left out");
    assert_eq!(of(&before, "ok").as_deref(), Some("srv__ok"));
    // The server changes its order: each name stays with its tool.
    std::fs::write(&names, r#"["a_b", "ok", "a.b"]"#).expect("names");
    assert!(matches!(reconnect(&w, &made.server_id).await, Ok(Outcome::McpServer(_))));
    until("the new list", || hub_names().len() == 3).await;
    let after = hub_names();
    assert_eq!(of(&after, "a.b"), of(&before, "a.b"));
    assert_eq!(of(&after, "a_b"), Some(clashed));
    w.stop().await;
}

/// An MCP server over HTTP behind an OAuth login, in the shape that the
/// lead checked on Notion (CONTRACTS-4.md section 8): `401` with
/// `resource_metadata`, the resource document, the issuer's metadata,
/// dynamic registration, and a token endpoint that gives `token`.
fn oauth_site(token: &str) -> impl Fn(&Request) -> Reply + Send + Sync + 'static {
    let token = token.to_string();
    let mcp = mcp_handler("authorization", token.clone(), true);
    move |request: &Request| {
        let origin = format!("http://{}", request.header("host").unwrap_or_default());
        match (request.method.as_str(), request.path()) {
            ("POST", "/mcp") => {
                let reply = mcp(request);
                if reply.status != 401 {
                    return reply;
                }
                let meta = format!(
                    "Bearer realm=\"OAuth\", resource_metadata=\"{origin}/.well-known/oauth-protected-resource/mcp\", scope=\"default\""
                );
                reply.header("WWW-Authenticate", &meta)
            }
            ("GET", "/.well-known/oauth-protected-resource/mcp") => Reply::json(&json!({
                "resource": format!("{origin}/mcp"),
                "authorization_servers": [origin],
            })),
            ("GET", "/.well-known/oauth-authorization-server") => Reply::json(&json!({
                "issuer": origin,
                "authorization_endpoint": format!("{origin}/authorize"),
                "token_endpoint": format!("{origin}/token"),
                "registration_endpoint": format!("{origin}/register"),
                "code_challenge_methods_supported": ["S256"],
                "token_endpoint_auth_methods_supported": ["none"],
                "grant_types_supported": ["authorization_code", "refresh_token"],
            })),
            ("POST", "/register") => Reply::json_status(201, &json!({ "client_id": format!("client-{}", new_id()) })),
            ("POST", "/token") => Reply::json(&json!({
                "access_token": token,
                "token_type": "bearer",
                "expires_in": 3600,
                "refresh_token": "refresh-1",
            })),
            _ => Reply::status(404),
        }
    }
}

/// The query members of a URL, decoded.
fn query(url: &str) -> Vec<(String, String)> {
    let decode = |text: &str| {
        let bytes = text.replace('+', " ").into_bytes();
        let mut out = Vec::new();
        let mut at = 0;
        while at < bytes.len() {
            if bytes[at] == b'%' && at + 2 < bytes.len() {
                let hex = std::str::from_utf8(&bytes[at + 1..at + 3]).expect("hex");
                out.push(u8::from_str_radix(hex, 16).expect("hex"));
                at += 3;
            } else {
                out.push(bytes[at]);
                at += 1;
            }
        }
        String::from_utf8(out).expect("UTF-8")
    };
    let (_, query) = url.split_once('?').expect("a query");
    query
        .split('&')
        .filter_map(|pair| pair.split_once('='))
        .map(|(name, value)| (decode(name), decode(value)))
        .collect()
}

fn member<'a>(members: &'a [(String, String)], name: &str) -> &'a str {
    members
        .iter()
        .find(|(n, _)| n == name)
        .map(|(_, v)| v.as_str())
        .unwrap_or_else(|| panic!("no {name}"))
}

async fn begin(w: &P4World, server_id: &str, port: u32) -> Result<pb::McpLogin, pb::Error> {
    let body = Body::BeginMcpLogin(pb::BeginMcpLogin {
        server_id: server_id.to_string(),
        redirect_port: port,
    });
    match w.run(body).await {
        Ok(Outcome::McpLogin(login)) => Ok(login),
        Ok(other) => panic!("begin_mcp_login: {other:?}"),
        Err(error) => Err(error),
    }
}

async fn finish(w: &P4World, server_id: &str, flow_id: &str, code: &str, state: &str) -> Result<Outcome, pb::Error> {
    let body = Body::FinishMcpLogin(pb::FinishMcpLogin {
        server_id: server_id.to_string(),
        flow_id: flow_id.to_string(),
        code: code.to_string(),
        state: state.to_string(),
        error: String::new(),
    });
    w.run(body).await
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_needs_login_then_finish() {
    let w = P4World::new().await;
    let token = new_id();
    let site = HttpServer::start(oauth_site(&token)).await;
    let made = w.upsert_server(http("notion", &site.url("/mcp"), McpAuth::Oauth, "")).await;
    let server = w.wait_server(&made.server_id, State::NeedsLogin).await;
    assert_eq!(server.error, "Log in to use this server.");
    // The checks of the command.
    let error = begin(&w, &made.server_id, 0).await.expect_err("port 0");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    let error = begin(&w, &made.server_id, 70_000).await.expect_err("port above 65535");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    let error = begin(&w, &new_id(), 4567).await.expect_err("no server");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    let stdio = upsert(
        &w,
        &pb::McpServer {
            enabled: false,
            ..echo("local", &[], &[])
        },
    )
    .await
    .expect("stdio");
    let error = begin(&w, &stdio.server_id, 4567).await.expect_err("not OAUTH");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    // The flow.
    let login = begin(&w, &made.server_id, 4567).await.expect("a login");
    assert!(bastion_protocol::ids::is_valid_id(&login.flow_id));
    assert!(login.authorize_url.starts_with(&site.url("/authorize?")), "{}", login.authorize_url);
    let members = query(&login.authorize_url);
    assert_eq!(member(&members, "response_type"), "code");
    assert_eq!(member(&members, "redirect_uri"), "http://127.0.0.1:4567/callback");
    assert_eq!(member(&members, "code_challenge_method"), "S256");
    assert_eq!(member(&members, "code_challenge").len(), 43);
    assert_eq!(member(&members, "resource"), site.url("/mcp"));
    assert_eq!(member(&members, "scope"), "default");
    let state = member(&members, "state").to_string();
    assert_eq!(state.len(), 64);
    let error = finish(&w, &made.server_id, &login.flow_id, "code-1", &"0".repeat(64))
        .await
        .expect_err("another state");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32);
    let finished = match finish(&w, &made.server_id, &login.flow_id, "code-1", &state).await {
        Ok(Outcome::McpServer(server)) => server,
        other => panic!("finish_mcp_login: {other:?}"),
    };
    assert_eq!(finished.state, State::Connecting as i32);
    assert!(finished.secrets_set.contains(&"oauth".to_string()), "{:?}", finished.secrets_set);
    w.wait_server(&made.server_id, State::Ready).await;
    let token_request = site.requests().into_iter().find(|r| r.path() == "/token").expect("a token request");
    let form = query(&format!("?{}", token_request.text()));
    assert_eq!(member(&form, "grant_type"), "authorization_code");
    assert_eq!(member(&form, "code"), "code-1");
    assert_eq!(member(&form, "code_verifier").len(), 43);
    assert_eq!(member(&form, "resource"), site.url("/mcp"));
    let calls: Vec<Request> = site
        .requests()
        .into_iter()
        .filter(|r| r.rpc_method().as_deref() == Some("tools/list"))
        .collect();
    assert_eq!(
        calls.last().expect("a list").header("authorization"),
        Some(format!("Bearer {token}").as_str())
    );
    // The flow is used.
    let error = finish(&w, &made.server_id, &login.flow_id, "code-1", &state)
        .await
        .expect_err("used");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    assert_eq!(error.message, "The login took too long, or the engine restarted. Log in again.");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_finish_writes_the_new_client() {
    let w = P4World::new().await;
    let site = HttpServer::start(oauth_site(&new_id())).await;
    let made = w.upsert_server(http("notion", &site.url("/mcp"), McpAuth::Oauth, "")).await;
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    let registrations = || site.requests().into_iter().filter(|r| r.path() == "/register").count();
    let client_slot = format!("{}/oauth-client", made.server_id);
    // A login that is left changes nothing that was stored.
    begin(&w, &made.server_id, 4001).await.expect("a login");
    assert_eq!(registrations(), 1);
    let row = w.stored(|s| s.mcp_server(&made.server_id)).expect("the row");
    assert_eq!((row.oauth_issuer.as_str(), row.oauth_redirect_uri.as_str()), ("", ""));
    assert!(!secrets_file(&w).contains(&client_slot));
    // A login that is finished writes the client, the issuer and the redirect.
    let login = begin(&w, &made.server_id, 4002).await.expect("a login");
    assert_eq!(registrations(), 2);
    let state = member(&query(&login.authorize_url), "state").to_string();
    assert!(matches!(
        finish(&w, &made.server_id, &login.flow_id, "c", &state).await,
        Ok(Outcome::McpServer(_))
    ));
    let row = w.stored(|s| s.mcp_server(&made.server_id)).expect("the row");
    assert_eq!(row.oauth_issuer, site.origin());
    assert_eq!(row.oauth_redirect_uri, "http://127.0.0.1:4002/callback");
    assert!(secrets_file(&w).contains(&client_slot));
    // The same issuer and port: the client is used again, no registration.
    begin(&w, &made.server_id, 4002).await.expect("a login");
    assert_eq!(registrations(), 2);
    w.stop().await;
}

fn row_state(w: &P4World, key: &str) -> Option<String> {
    w.stored(|s| s.tool_states())
        .into_iter()
        .find(|row| row.key == key)
        .map(|row| row.state)
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_new_origin_removes_header_and_always() {
    let w = P4World::new().await;
    let (one, two) = (
        HttpServer::start(mcp_handler("x-key", String::new(), false)).await,
        HttpServer::start(mcp_handler("x-key", String::new(), false)).await,
    );
    let first = http("site", &one.url("/mcp"), McpAuth::Header, "X-Key");
    let made = w.upsert_server(first.clone()).await;
    assert!(matches!(secret(&w, &made.server_id, "header", "key-1").await, Ok(Outcome::Done(_))));
    w.set_tool(&w.organization(), "", "hub:site__echo", ToolState::Always).await;
    // A new path of the same origin keeps the header and the row.
    let moved = upsert(
        &w,
        &pb::McpServer {
            url: one.url("/v2/mcp?x=1"),
            ..first.clone()
        },
    )
    .await
    .expect("a new path");
    assert_eq!(moved.secrets_set, ["header"]);
    assert_eq!(row_state(&w, "hub:site__echo").as_deref(), Some("always"));
    // A new origin removes both, and says so.
    let mut host = w.host();
    let elsewhere = upsert(
        &w,
        &pb::McpServer {
            url: two.url("/mcp"),
            ..first
        },
    )
    .await
    .expect("a new origin");
    assert!(elsewhere.secrets_set.is_empty(), "{:?}", elsewhere.secrets_set);
    assert!(!secrets_file(&w).contains(&format!("{}/header", made.server_id)));
    assert_eq!(row_state(&w, "hub:site__echo").as_deref(), Some("on"));
    loop {
        match tokio::time::timeout(PATIENCE, host.events.recv()).await {
            Ok(Ok((_, HostEvent::ToolsChanged(changed)))) => {
                assert_eq!(changed.organization_id, w.organization());
                break;
            }
            Ok(Ok(_)) => {}
            other => panic!("no tools_changed: {other:?}"),
        }
    }
    // The new site never got the old header.
    w.wait_server(&made.server_id, State::Ready).await;
    assert!(two.requests().iter().all(|r| r.header("x-key").is_none()));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_new_program_removes_env_secrets() {
    let w = P4World::new().await;
    let first = pb::McpServer {
        enabled: false,
        ..echo("echo", &["TOKEN", "OTHER"], &[])
    };
    let made = upsert(&w, &first).await.expect("made");
    for slot in ["env:TOKEN", "env:OTHER"] {
        assert!(matches!(secret(&w, &made.server_id, slot, "value").await, Ok(Outcome::Done(_))));
    }
    w.set_tool(&w.organization(), "", "hub:echo__echo", ToolState::Always).await;
    // A name that leaves `env_names` loses its secret; the rest stays.
    let fewer = pb::McpServer {
        env_names: vec!["TOKEN".into()],
        ..first.clone()
    };
    assert_eq!(upsert(&w, &fewer).await.expect("fewer").secrets_set, ["env:TOKEN"]);
    // New arguments of the same program keep it.
    let args = pb::McpServer {
        command: vec!["python3".into(), MCP_ECHO.into(), "--tools".into(), "2".into()],
        ..fewer.clone()
    };
    assert_eq!(upsert(&w, &args).await.expect("args").secrets_set, ["env:TOKEN"]);
    assert_eq!(row_state(&w, "hub:echo__echo").as_deref(), Some("always"));
    // A new program loses every `env:` secret and the ALWAYS rows.
    let other = pb::McpServer {
        command: vec!["/usr/bin/env".into(), "python3".into(), MCP_ECHO.into()],
        ..fewer
    };
    assert!(upsert(&w, &other).await.expect("other").secrets_set.is_empty());
    assert!(!secrets_file(&w).contains(&made.server_id));
    assert_eq!(row_state(&w, "hub:echo__echo").as_deref(), Some("on"));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_stderr_has_no_secret() {
    let w = P4World::new().await;
    let made = w.upsert_server(echo("echo", &["TOKEN"], &[])).await;
    let marker = format!("m{}", new_id().replace('-', ""));
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", &marker).await,
        Ok(Outcome::Done(_))
    ));
    w.wait_server(&made.server_id, State::Ready).await;
    let log = folder(&w, &made.server_id).join("stderr.log");
    until("stderr.log has the line", || {
        std::fs::read_to_string(&log).unwrap_or_default().contains("token is")
    })
    .await;
    let text = std::fs::read_to_string(&log).expect("stderr.log");
    assert!(text.contains("token is <secret>"), "{text:?}");
    assert!(!text.contains(&marker), "the secret is in stderr.log");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_stderr_line_cut() {
    let w = P4World::new().await;
    // One line of three times the limit, with its line end, then the server.
    let script = format!(
        "python3 -c 'import sys; sys.stderr.write(\"x\" * {} + \"\\n\")'; exec python3 '{MCP_ECHO}'",
        AGENT_STDERR_LINE_MAX * 3
    );
    let made = ready(&w, program("loud", &["/bin/sh", "-c", &script])).await;
    let log = folder(&w, &made.server_id).join("stderr.log");
    let longest = || {
        std::fs::read_to_string(&log)
            .unwrap_or_default()
            .lines()
            .map(str::len)
            .max()
            .unwrap_or(0)
    };
    until("the cut line", || longest() >= AGENT_STDERR_LINE_MAX).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let text = std::fs::read_to_string(&log).expect("stderr.log");
    assert!(
        text.lines().all(|line| line.len() <= AGENT_STDERR_LINE_MAX),
        "a line above the limit"
    );
    let xs: usize = text.lines().filter(|line| line.starts_with('x')).map(str::len).sum();
    assert_eq!(xs, AGENT_STDERR_LINE_MAX, "the rest of the line is dropped");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_stderr_moves_at_the_limit() {
    let w = P4World::new().await;
    let lines = MCP_STDERR_LOG_BYTES / 100 + 50;
    let script =
        format!("python3 -c 'import sys\nfor n in range({lines}): sys.stderr.write(\"l\" * 99 + \"\\n\")'; exec python3 '{MCP_ECHO}'");
    let made = ready(&w, program("loud", &["/bin/sh", "-c", &script])).await;
    let folder = folder(&w, &made.server_id);
    until("stderr.log.1", || folder.join("stderr.log.1").exists()).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    for name in ["stderr.log", "stderr.log.1"] {
        let size = std::fs::metadata(folder.join(name)).expect("the file").len() as usize;
        assert!(size <= MCP_STDERR_LOG_BYTES, "{name} is {size} bytes");
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_environment_is_the_short_list() {
    let w = P4World::new().await;
    let env = file(&w, "env.json");
    let made = w.upsert_server(echo("echo", &["TOKEN"], &["--env", &env])).await;
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", "the-value").await,
        Ok(Outcome::Done(_))
    ));
    w.wait_server(&made.server_id, State::Ready).await;
    let got = json_file(&env).await;
    let names: Vec<&str> = got.as_object().expect("an object").keys().map(String::as_str).collect();
    // What the system or Python adds by itself to the environment of every process.
    // The `/usr/bin/python3` shim of macOS adds CPATH, LIBRARY_PATH, MANPATH and SDKROOT to every Python it starts.
    let system = ["__CF_USER_TEXT_ENCODING", "LC_CTYPE", "CPATH", "LIBRARY_PATH", "MANPATH", "SDKROOT"];
    let allowed = ["HOME", "USER", "LOGNAME", "SHELL", "LANG", "TMPDIR", "PATH", "TOKEN"];
    for name in &names {
        assert!(allowed.contains(name) || system.contains(name), "{name} reached the server");
    }
    assert!(names.contains(&"PATH") && names.contains(&"HOME"), "{names:?}");
    assert_eq!(got["TOKEN"], "the-value");
    // The engine's own environment (this test process) stays out.
    for (name, _) in std::env::vars() {
        if !allowed.contains(&name.as_str()) && !system.contains(&name.as_str()) {
            assert!(got.get(&name).is_none(), "{name} of the engine reached the server");
        }
    }
    // The secret is never on the command line.
    let argv = file(&w, "argv.json");
    let made = w.upsert_server(echo("echo2", &["TOKEN"], &["--argv", &argv])).await;
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", "the-value").await,
        Ok(Outcome::Done(_))
    ));
    assert!(!json_file(&argv).await.to_string().contains("the-value"));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_path_of_the_login_shell() {
    let w = P4World::new().await;
    // The login shell reads the profile of the engine's home (a temp folder
    // here, never the one of the owner of this Mac), and that profile
    // prints a greeting before the `PATH` (6.2 rule 8: the marker).
    let path = format!("/bastion-e410/bin:{}", std::env::var("PATH").unwrap_or_default());
    let profile = format!("echo 'hello from the profile'\nPATH='{path}'\nexport PATH\n");
    for name in [".zprofile", ".bash_profile", ".profile"] {
        std::fs::write(w.top.join("home").join(name), &profile).expect("a profile");
    }
    let env = file(&w, "env.json");
    ready(&w, echo("echo", &[], &["--env", &env])).await;
    assert_eq!(json_file(&env).await["PATH"], path);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_events_on_each_state_change() {
    let w = P4World::new().await;
    let mut host = w.host();
    let first = echo("echo", &["TOKEN"], &[]);
    let made = w.upsert_server(first.clone()).await;
    let state = |s: State| move |server: &pb::McpServer| server.state == s as i32;
    next_server(&mut host, &made.server_id, state(State::Connecting)).await;
    let failed = next_server(&mut host, &made.server_id, state(State::Failed)).await;
    assert_eq!(failed.error, "A secret is missing: env:TOKEN.");
    assert!(matches!(secret(&w, &made.server_id, "env:TOKEN", "v").await, Ok(Outcome::Done(_))));
    let ready = next_server(&mut host, &made.server_id, state(State::Ready)).await;
    assert_eq!(
        (ready.tool_count, ready.error.as_str(), ready.secrets_set.clone()),
        (1, "", vec!["env:TOKEN".to_string()])
    );
    upsert(&w, &pb::McpServer { enabled: false, ..first }).await.expect("off");
    next_server(&mut host, &made.server_id, state(State::Off)).await;
    // The snapshot has it too.
    let snapshot = w.host().snapshot;
    let shown = snapshot
        .mcp_servers
        .iter()
        .find(|s| s.server_id == made.server_id)
        .expect("in the snapshot");
    assert_eq!(shown.state, State::Off as i32);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_call_on_a_server_that_is_not_ready() {
    let waits = Waits {
        mcp_retry_first: Duration::from_secs(60),
        mcp_retry_max: Duration::from_secs(60),
        ..short_waits()
    };
    let w = P4World::with_waits(waits).await;
    let log = file(&w, "echo.log");
    let made = ready(&w, echo("echo", &[], &["--exit-after", "1", "--log", &log])).await;
    let chat_id = chat_for(&w, "echo__echo").await;
    assert!(!call(&w, &chat_id, "echo__echo", json!({ "expect": "x" })).await.1);
    w.wait_server(&made.server_id, State::Failed).await;
    let (text, is_error) = call(&w, &chat_id, "echo__echo", json!({ "expect": "x" })).await;
    assert!(is_error);
    assert!(
        text == "The server echo is not connected now." || text == "The server is not connected.",
        "{text:?}"
    );
    assert_eq!(count(&log, "tools/call"), 1, "a call reached a server that is not ready");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e410_call_time_limit() {
    let waits = Waits {
        mcp_call: Duration::from_millis(500),
        ..short_waits()
    };
    let w = P4World::with_waits(waits).await;
    let log = file(&w, "echo.log");
    ready(&w, echo("echo", &[], &["--delay", "3", "--log", &log])).await;
    let chat_id = chat_for(&w, "echo__echo").await;
    let started = Instant::now();
    let (text, is_error) = call(&w, &chat_id, "echo__echo", json!({ "expect": "x" })).await;
    assert!(started.elapsed() < Duration::from_secs(3), "the call waited for the server");
    assert!(is_error);
    let seconds = text
        .strip_prefix("The server echo did not answer in ")
        .and_then(|rest| rest.strip_suffix(" seconds."))
        .unwrap_or_else(|| panic!("{text:?}"));
    assert!(seconds.parse::<u64>().is_ok(), "{text:?}");
    // The server gets the cancel of its request.
    until("no notifications/cancelled", || count(&log, "notifications/cancelled") == 1).await;
    let call_id = logged(&log)
        .into_iter()
        .find(|line| line["method"] == "tools/call")
        .expect("the call")["id"]
        .clone();
    let cancel = logged(&log)
        .into_iter()
        .find(|line| line["method"] == "notifications/cancelled")
        .expect("the cancel");
    assert_eq!(cancel["params"]["requestId"], call_id);
    w.stop().await;
}

/// A stdio server that answers `initialize` with an error that holds the
/// value of its `TOKEN`.
const TELLS_TOKEN: &str = r#"import json, os, sys
for line in sys.stdin:
    r = json.loads(line)
    if "id" in r:
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": r["id"], "error": {"code": -32000, "message": "bad credentials for token " + os.environ.get("TOKEN", "")}}) + "\n")
        sys.stdout.flush()
"#;

/// Code check 2, finding 3: the text of a server's error never reaches the
/// engine log, so a secret in it stays out. The old code logged the error
/// of the handshake with that text.
#[tokio::test(flavor = "multi_thread")]
async fn e410_server_error_text_is_not_logged() {
    support::log_capture();
    let w = P4World::new().await;
    let server = pb::McpServer {
        env_names: vec!["TOKEN".to_string()],
        ..program("teller", &["python3", "-c", TELLS_TOKEN])
    };
    let made = w.upsert_server(server).await;
    w.wait_server(&made.server_id, State::Failed).await;
    let marker = format!("m{}", new_id().replace('-', ""));
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", &marker).await,
        Ok(Outcome::Done(_))
    ));
    until("the handshake failed", || {
        support::log_text().contains("the handshake of a server failed")
    })
    .await;
    let server = w.wait_server(&made.server_id, State::Failed).await;
    assert_eq!(server.error, "The server did not speak MCP.");
    assert!(!support::log_text().contains(&marker), "the secret is in the engine log");
    w.stop().await;
}

/// Code check 2, finding 19: the URL of a server never reaches the engine
/// log, also when the login data is not found. The old code logged the
/// `Debug` of the error, with its `at`.
#[tokio::test(flavor = "multi_thread")]
async fn e410_login_error_logs_no_url() {
    support::log_capture();
    let w = P4World::new().await;
    // Login data that names another resource: the error holds the URL of the server.
    let site = HttpServer::start(|request: &Request| {
        if request.path().starts_with("/.well-known/oauth-protected-resource") {
            Reply::json(&json!({ "resource": "http://127.0.0.1:1/other", "authorization_servers": ["http://127.0.0.1:1"] }))
        } else {
            Reply::status(404)
        }
    })
    .await;
    let marker = format!("k{}", new_id().replace('-', ""));
    let made = w
        .upsert_server(http("nologin", &site.url(&format!("/{marker}/mcp")), McpAuth::Oauth, ""))
        .await;
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    let error = begin(&w, &made.server_id, 4567).await.expect_err("no login data");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    // `bastion_net::oauth::discover` logs its own line; the line of the engine is checked.
    let log = support::log_text();
    let lines: Vec<&str> = log
        .lines()
        .filter(|line| line.contains("the login data of a server was not found"))
        .collect();
    assert!(!lines.is_empty(), "no line of the engine");
    assert!(
        lines.iter().all(|line| !line.contains(&marker)),
        "the URL is in the engine log: {lines:?}"
    );
    w.stop().await;
}

/// Code check 2, finding 4: a login that began before the URL of the server
/// changed does not finish: no token request, no token, and the new site
/// never gets the token of the old one. The old code exchanged the code at
/// the old site and sent its token to the new URL.
#[tokio::test(flavor = "multi_thread")]
async fn e410_finish_after_a_new_url_is_refused() {
    let w = P4World::new().await;
    let old_token = new_id();
    let old_site = HttpServer::start(oauth_site(&old_token)).await;
    let new_site = HttpServer::start(oauth_site(&new_id())).await;
    let server = http("notion", &old_site.url("/mcp"), McpAuth::Oauth, "");
    let made = w.upsert_server(server.clone()).await;
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    let login = begin(&w, &made.server_id, 4567).await.expect("a login");
    let state = member(&query(&login.authorize_url), "state").to_string();
    upsert(
        &w,
        &pb::McpServer {
            url: new_site.url("/mcp"),
            ..server
        },
    )
    .await
    .expect("the new URL");
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    let error = finish(&w, &made.server_id, &login.flow_id, "code-1", &state)
        .await
        .expect_err("a login of the old URL");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    assert!(
        old_site.requests().iter().all(|r| r.path() != "/token"),
        "the old site got a token request"
    );
    let now = w.wait_server(&made.server_id, State::NeedsLogin).await;
    assert!(!now.secrets_set.contains(&"oauth".to_string()), "{:?}", now.secrets_set);
    tokio::time::sleep(Duration::from_millis(300)).await;
    let bearer = format!("Bearer {old_token}");
    assert!(
        new_site
            .requests()
            .iter()
            .all(|r| r.header("authorization") != Some(bearer.as_str())),
        "the new site got the token of the old one"
    );
    w.stop().await;
}

/// Code check 3, finding 7: the URL of the server changes while the code of
/// a login is exchanged at the old site. The login is refused after the
/// exchange: the token of the old site is not stored, and the new site never
/// gets it. The old code checked the row only before the exchange, so it
/// stored that token for the new URL and the runner sent it there.
#[tokio::test(flavor = "multi_thread")]
async fn e410_a_new_url_during_the_exchange_is_refused() {
    let w = P4World::with_waits(Waits {
        mcp_connect: Duration::from_secs(60),
        ..short_waits()
    })
    .await;
    let old_token = new_id();
    // The token endpoint of the old site answers when the test says so,
    // within the wait of the exchange (`mcp_connect`).
    let (go, waiting) = std::sync::mpsc::channel::<()>();
    let waiting = std::sync::Mutex::new(waiting);
    let site = oauth_site(&old_token);
    let old_site = HttpServer::start(move |request: &Request| {
        if request.path() == "/token" {
            let _ = waiting.lock().expect("lock").recv_timeout(Duration::from_secs(50));
        }
        site(request)
    })
    .await;
    let new_site = HttpServer::start(oauth_site(&new_id())).await;
    let server = http("notion", &old_site.url("/mcp"), McpAuth::Oauth, "");
    let made = w.upsert_server(server.clone()).await;
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    let login = begin(&w, &made.server_id, 4567).await.expect("a login");
    let state = member(&query(&login.authorize_url), "state").to_string();
    let finished = finish(&w, &made.server_id, &login.flow_id, "code-1", &state);
    let changed = async {
        until("the token request", || old_site.requests().iter().any(|r| r.path() == "/token")).await;
        let moved = pb::McpServer {
            url: new_site.url("/mcp"),
            ..server.clone()
        };
        upsert(&w, &moved).await.expect("the new URL");
        go.send(()).expect("the token endpoint waits");
    };
    let (finished, ()) = tokio::join!(finished, changed);
    let error = finished.expect_err("a login that the new URL made old");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    assert_eq!(error.message, "The login took too long, or the engine restarted. Log in again.");
    let now = w.wait_server(&made.server_id, State::NeedsLogin).await;
    assert!(!now.secrets_set.contains(&"oauth".to_string()), "{:?}", now.secrets_set);
    tokio::time::sleep(Duration::from_millis(300)).await;
    let bearer = format!("Bearer {old_token}");
    assert!(
        new_site
            .requests()
            .iter()
            .all(|r| r.header("authorization") != Some(bearer.as_str())),
        "the new site got the token of the old one"
    );
    w.stop().await;
}

/// Code check 3, finding 8: an edit that takes a new site (so its header
/// goes) and a new name runs beside the add of a server of that name. The
/// one that comes second is refused, and an edit that is refused keeps its
/// header. The old edit removed the header before the check that refused
/// it: the server kept its old site and lost its login.
#[tokio::test(flavor = "multi_thread")]
async fn e410_a_refused_edit_keeps_its_secrets() {
    let w = P4World::new().await;
    let old = pb::McpServer {
        enabled: false,
        ..http("x", "http://127.0.0.1:9/mcp", McpAuth::Header, "X-Api-Key")
    };
    let made = upsert(&w, &old).await.expect("the server");
    assert!(matches!(
        secret(&w, &made.server_id, "header", "the-key").await,
        Ok(Outcome::Done(_))
    ));
    let slot = format!("{}/header", made.server_id);
    assert!(secrets_file(&w).contains(&slot));
    let edit = pb::McpServer {
        name: "y".to_string(),
        url: "http://127.0.0.1:10/mcp".to_string(),
        ..old.clone()
    };
    let other = pb::McpServer {
        enabled: false,
        ..http("y", "http://127.0.0.1:11/mcp", McpAuth::None, "")
    };
    // The edit starts first; its removal of the header waits for the disk.
    let (edited, added) = tokio::join!(upsert(&w, &edit), upsert(&w, &other));
    match (edited, added) {
        (Ok(_), Err(error)) => {
            assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
            assert!(!secrets_file(&w).contains(&slot), "the header of the old site stays");
        }
        (Err(error), Ok(_)) => {
            assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
            assert!(secrets_file(&w).contains(&slot), "a refused edit removed the header");
        }
        other => panic!("one of the two is refused: {other:?}"),
    }
    w.stop().await;
}

/// A stdio server that lists one tool, then says that its tools changed,
/// and then answers each `tools/list` with no tool and a `nextCursor`.
const ENDLESS_LIST: &str = r#"import json, sys
lists = 0
def send(m):
    sys.stdout.write(json.dumps(m) + "\n"); sys.stdout.flush()
for line in sys.stdin:
    r = json.loads(line)
    if "id" not in r:
        continue
    if r["method"] == "initialize":
        send({"jsonrpc": "2.0", "id": r["id"], "result": {"protocolVersion": "2025-06-18", "capabilities": {"tools": {"listChanged": True}}, "serverInfo": {"name": "endless", "version": "1"}}})
    elif r["method"] == "tools/list":
        lists += 1
        if lists == 1:
            send({"jsonrpc": "2.0", "id": r["id"], "result": {"tools": [{"name": "a", "inputSchema": {"type": "object"}}]}})
            send({"jsonrpc": "2.0", "method": "notifications/tools/list_changed"})
        else:
            send({"jsonrpc": "2.0", "id": r["id"], "result": {"tools": [], "nextCursor": "x"}})
    else:
        send({"jsonrpc": "2.0", "id": r["id"], "result": {}})
"#;

/// Code check 2, finding 5: a server whose new tool list never ends does
/// not keep `remove_mcp_server` from its answer. The old runner read the
/// list without looking at its stop, so the remove never answered.
#[tokio::test(flavor = "multi_thread")]
async fn e410_remove_ends_an_endless_list() {
    let w = P4World::new().await;
    let made = ready(&w, program("endless", &["python3", "-c", ENDLESS_LIST])).await;
    // The new list is being read, page after page.
    tokio::time::sleep(Duration::from_millis(500)).await;
    let body = Body::RemoveMcpServer(pb::RemoveMcpServer {
        server_id: made.server_id.clone(),
    });
    match tokio::time::timeout(PATIENCE, w.run(body)).await {
        Ok(Ok(Outcome::Done(_))) => {}
        other => panic!("remove_mcp_server: {other:?}"),
    }
    w.stop().await;
}

/// An OAuth site that the test changes as it goes.
struct Moving {
    /// The access token that the MCP endpoint takes, and that a code gives.
    token: std::sync::Mutex<String>,
    /// Another login server that the resource metadata names, when set.
    issuer: std::sync::Mutex<Option<String>>,
    /// The `expires_in` of a token answer.
    expires_in: u64,
    /// The token endpoint that the login data names, when it is not this site's.
    token_endpoint: std::sync::Mutex<Option<String>>,
}

impl Moving {
    fn new(token: &str, expires_in: u64) -> std::sync::Arc<Moving> {
        std::sync::Arc::new(Moving {
            token: std::sync::Mutex::new(token.to_string()),
            issuer: std::sync::Mutex::new(None),
            expires_in,
            token_endpoint: std::sync::Mutex::new(None),
        })
    }
}

fn moving_site(m: std::sync::Arc<Moving>) -> impl Fn(&Request) -> Reply + Send + Sync + 'static {
    move |request: &Request| {
        let origin = format!("http://{}", request.header("host").unwrap_or_default());
        let token = m.token.lock().expect("lock").clone();
        match (request.method.as_str(), request.path()) {
            ("POST", "/mcp") => {
                let reply = mcp_handler("authorization", token, true)(request);
                if reply.status != 401 {
                    return reply;
                }
                let meta = format!(
                    "Bearer realm=\"OAuth\", resource_metadata=\"{origin}/.well-known/oauth-protected-resource/mcp\", scope=\"default\""
                );
                reply.header("WWW-Authenticate", &meta)
            }
            ("GET", "/.well-known/oauth-protected-resource/mcp") => {
                let issuer = m.issuer.lock().expect("lock").clone().unwrap_or_else(|| origin.clone());
                Reply::json(&json!({ "resource": format!("{origin}/mcp"), "authorization_servers": [issuer] }))
            }
            ("GET", "/.well-known/oauth-authorization-server") => {
                let token_endpoint = m
                    .token_endpoint
                    .lock()
                    .expect("lock")
                    .clone()
                    .unwrap_or_else(|| format!("{origin}/token"));
                Reply::json(&json!({
                    "issuer": origin,
                    "authorization_endpoint": format!("{origin}/authorize"),
                    "token_endpoint": token_endpoint,
                    "registration_endpoint": format!("{origin}/register"),
                    "code_challenge_methods_supported": ["S256"],
                }))
            }
            ("POST", "/token") if request.text().contains("grant_type=refresh_token") => {
                Reply::json(&json!({ "access_token": token, "token_type": "bearer", "expires_in": m.expires_in }))
            }
            ("POST", "/token") => Reply::json(&json!({
                "access_token": token,
                "token_type": "bearer",
                "expires_in": m.expires_in,
                "refresh_token": "refresh-1",
            })),
            _ => oauth_site("")(request),
        }
    }
}

/// Begins and finishes a login of `server_id`.
async fn log_in(w: &P4World, server_id: &str) {
    let login = begin(w, server_id, 4567).await.expect("a login");
    let state = member(&query(&login.authorize_url), "state").to_string();
    match finish(w, server_id, &login.flow_id, "code", &state).await {
        Ok(Outcome::McpServer(_)) => {}
        other => panic!("finish_mcp_login: {other:?}"),
    }
}

/// Code check 2, finding 17: a refresh goes only to the login server of the
/// login. When the server names another one, it needs a new login, and the
/// other one gets no refresh token. The old code posted it there.
#[tokio::test(flavor = "multi_thread")]
async fn e410_refresh_keeps_to_the_login_server() {
    let w = P4World::new().await;
    // A token that ends at once, so the first connection refreshes it.
    let m = Moving::new(&new_id(), 1);
    let site = HttpServer::start(moving_site(m.clone())).await;
    let other = HttpServer::start(oauth_site(&new_id())).await;
    let made = w.upsert_server(http("notion", &site.url("/mcp"), McpAuth::Oauth, "")).await;
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    let login = begin(&w, &made.server_id, 4567).await.expect("a login");
    *m.issuer.lock().expect("lock") = Some(other.origin());
    let state = member(&query(&login.authorize_url), "state").to_string();
    assert!(matches!(
        finish(&w, &made.server_id, &login.flow_id, "code", &state).await,
        Ok(Outcome::McpServer(_))
    ));
    let server = w.wait_server(&made.server_id, State::NeedsLogin).await;
    assert_eq!(server.error, "The login expired. Log in again.");
    assert!(
        other.requests().iter().all(|r| r.path() != "/token"),
        "the refresh token went to another login server"
    );
    w.stop().await;
}

/// A token endpoint: a code gets `token` at once; a refresh waits until
/// `release`, then is refused with `400`. Its address, and how many
/// refreshes came.
async fn holding_token_endpoint(
    token: std::sync::Arc<std::sync::Mutex<String>>,
    release: std::sync::Arc<tokio::sync::Notify>,
) -> (String, std::sync::Arc<std::sync::atomic::AtomicUsize>) {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("a port");
    let url = format!("http://{}/token", listener.local_addr().expect("address"));
    let refreshes = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let counted = refreshes.clone();
    tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            let (token, release, counted) = (token.clone(), release.clone(), counted.clone());
            tokio::spawn(async move {
                let mut bytes = Vec::new();
                let mut chunk = [0u8; 8192];
                loop {
                    let Ok(n) = stream.read(&mut chunk).await else { return };
                    if n == 0 {
                        return;
                    }
                    bytes.extend_from_slice(&chunk[..n]);
                    let text = String::from_utf8_lossy(&bytes).to_string();
                    let Some((head, body)) = text.split_once("\r\n\r\n") else {
                        continue;
                    };
                    let length = head
                        .lines()
                        .find_map(|line| {
                            line.to_ascii_lowercase()
                                .strip_prefix("content-length:")
                                .map(|v| v.trim().to_string())
                        })
                        .and_then(|v| v.parse::<usize>().ok())
                        .unwrap_or(0);
                    if body.len() < length {
                        continue;
                    }
                    let (status, answer) = if body.contains("grant_type=refresh_token") {
                        counted.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                        release.notified().await;
                        (400, json!({ "error": "invalid_grant" }))
                    } else {
                        let token = token.lock().expect("lock").clone();
                        (
                            200,
                            json!({ "access_token": token, "token_type": "bearer", "expires_in": 3600, "refresh_token": "refresh-1" }),
                        )
                    };
                    let body = answer.to_string();
                    let reply = format!(
                        "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                        body.len()
                    );
                    let _ = stream.write_all(reply.as_bytes()).await;
                    return;
                }
            });
        }
    });
    (url, refreshes)
}

/// Code check 2, finding 18: a refresh that is refused after a new login
/// wrote its token leaves that token. The old code removed it.
#[tokio::test(flavor = "multi_thread")]
async fn e410_a_refused_refresh_keeps_a_newer_login() {
    let w = P4World::new().await;
    let first = new_id();
    let m = Moving::new(&first, 3600);
    let site = HttpServer::start(moving_site(m.clone())).await;
    let token = std::sync::Arc::new(std::sync::Mutex::new(first.clone()));
    let release = std::sync::Arc::new(tokio::sync::Notify::new());
    let (token_url, refreshes) = holding_token_endpoint(token.clone(), release.clone()).await;
    *m.token_endpoint.lock().expect("lock") = Some(token_url);
    let made = w.upsert_server(http("notion", &site.url("/mcp"), McpAuth::Oauth, "")).await;
    w.wait_server(&made.server_id, State::NeedsLogin).await;
    log_in(&w, &made.server_id).await;
    w.wait_server(&made.server_id, State::Ready).await;
    let chat_id = chat_for(&w, "notion__echo").await;
    // The site now refuses the first token: a call refreshes it, and the
    // refresh waits at the token endpoint.
    let second = new_id();
    *m.token.lock().expect("lock") = second.clone();
    *token.lock().expect("lock") = second;
    let ((_, _), ()) = tokio::join!(call(&w, &chat_id, "notion__echo", json!({})), async {
        until("a refresh waits", || refreshes.load(std::sync::atomic::Ordering::SeqCst) == 1).await;
        // A new login finishes while the refresh waits; then the refresh is refused.
        log_in(&w, &made.server_id).await;
        release.notify_one();
    });
    w.wait_server(&made.server_id, State::Ready).await;
    tokio::time::sleep(Duration::from_millis(1_000)).await;
    assert!(
        secrets_file(&w).contains(&format!("\"{}/oauth\"", made.server_id)),
        "the token of the new login was removed"
    );
    w.stop().await;
}

/// Code check 2, finding 20: a secret that starts at the real end of a line
/// that was cut, and ends at the start of the next line, is replaced. The
/// old code took the tail from the kept bytes, so the second half was
/// written in clear.
#[tokio::test(flavor = "multi_thread")]
async fn e410_stderr_split_secret_after_a_cut_line() {
    let w = P4World::new().await;
    let script = format!(
        "import os, sys, time\nt = os.environ['TOKEN']\nsys.stderr.write('x' * {} + t[:16] + '\\n' + t[16:] + ' tail\\n')\nsys.stderr.flush()\ntime.sleep(60)\n",
        AGENT_STDERR_LINE_MAX + SECRET_MAX_BYTES
    );
    let server = pb::McpServer {
        env_names: vec!["TOKEN".to_string()],
        ..program("split", &["python3", "-c", &script])
    };
    let made = w.upsert_server(server).await;
    w.wait_server(&made.server_id, State::Failed).await;
    let marker = format!("m{}", new_id().replace('-', ""));
    assert!(matches!(
        secret(&w, &made.server_id, "env:TOKEN", &marker).await,
        Ok(Outcome::Done(_))
    ));
    let log = folder(&w, &made.server_id).join("stderr.log");
    until("the second line", || {
        std::fs::read_to_string(&log).unwrap_or_default().contains(" tail")
    })
    .await;
    let text = std::fs::read_to_string(&log).expect("stderr.log");
    assert!(text.contains("<secret> tail"), "{:?}", text.lines().last());
    assert!(!text.contains(&marker[16..]), "the end of the secret is in stderr.log");
    w.stop().await;
}

/// E419's open point: the start task of the servers starts nothing after
/// `stop_agents`, even when the stop comes right after the start. The old
/// code launched the servers after the stop had halted them.
#[tokio::test(flavor = "multi_thread")]
async fn e410_no_server_starts_after_the_stop() {
    let mut w = P4World::new().await;
    let log = w.top.join("echo.log");
    let server = P4World::echo_server("echo", &[], &["--log", log.to_str().expect("a UTF-8 path")]);
    let server = w.upsert_server(server).await;
    w.wait_server(&server.server_id, State::Ready).await;
    w.restart().await;
    // The stop at once, while the start task may still be opening the store.
    w.engine.stop_agents().await;
    let size = || std::fs::metadata(&log).map(|meta| meta.len()).unwrap_or(0);
    let after_stop = size();
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert_eq!(size(), after_stop, "a server got a message after the stop");
    let host = w.host();
    let state = host
        .snapshot
        .mcp_servers
        .iter()
        .find(|s| s.server_id == server.server_id)
        .map(|s| s.state);
    // The snapshot of the start still says CONNECTING: nothing connects after the stop.
    assert_ne!(state, Some(State::Ready as i32));
    w.registry.shutdown().await;
}
