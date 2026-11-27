//! Card E419: the wiring of part 4 in the engine (CONTRACTS-4.md sections 2,
//! 3, 4.2 rule 3, 7.3, 7.4, 14.5 rule 1, 21.2, 21.4). The guards are tested
//! through real connections of `pitwall_net`: the local socket and the
//! WebSocket of a test engine, with the device `cli`, a device of the owner
//! and the app. The engine sits behind `Relay`, so a panic of a card that is
//! not built yet fails the test at once.

mod common;
mod support;

use std::future::Future;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

use common::archive_world::{archive_keeping_all, delete, work};
use common::engine_world::EngineWorld;
use pitwall_core::{BUILD, EngineError};
use pitwall_net::client::{Client, Credentials, Incoming};
use pitwall_net::conn::{self, Host, Via};
use pitwall_net::devices::{CLI_DEVICE_ID, DeviceStore};
use pitwall_net::local::LocalListener;
use pitwall_net::ws::{self, PeerIdentity};
use pitwall_protocol::ids::{StreamName, new_id};
use pitwall_protocol::message::encode_client;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body as EventBody;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{ApprovalOption, ErrorCode, McpAuth, McpServerState as State, McpTransport, ResetReason, ToolState};
use pitwall_term::registry::{Caller, DeviceSubscription, SessionSubscription, Upper};
use pitwall_work::engine::{Engine, EngineRole};
use prost::Message;
use serde_json::{Value, json};
use support::http::{HttpServer, mcp_handler};
use support::{P4World, PATIENCE, result_text, tools_call};
use tokio::sync::watch;

/// The fixed text of the guard of section 2.
const USE_THE_APP: &str = "Use the app.";

/// Every peer of the WebSocket is the owner.
struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }
}

/// The head of the error that `Relay` gives for a command whose task panicked.
const PANICKED: &str = "the engine panicked: ";

/// The upper engine of the registry of a `Net`, in front of its engine: a
/// command (or a subscribe of `device`) runs in a task of its own, and a
/// panic there (a body of a card that is not built yet) comes back at once
/// as the error `PANICKED`, which `command` turns into a panic of the test.
/// Without it the connection would wait `PATIENCE` for a result. It is set
/// before the engine starts (only the first `set_upper` counts), and gets
/// the engine after.
struct Relay(Arc<OnceLock<Engine>>);

type Boxed<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// The text of a panic.
fn panic_text(error: tokio::task::JoinError) -> String {
    match error.try_into_panic() {
        Ok(payload) => payload
            .downcast_ref::<String>()
            .cloned()
            .or_else(|| payload.downcast_ref::<&str>().map(|text| text.to_string()))
            .unwrap_or_default(),
        Err(error) => error.to_string(),
    }
}

fn caught(command_id: String, run: Boxed<pb::CommandResult>) -> Boxed<pb::CommandResult> {
    Box::pin(async move {
        match tokio::spawn(run).await {
            Ok(result) => result,
            Err(error) => pb::CommandResult {
                command_id,
                result: Some(Outcome::Error(pb::Error {
                    code: ErrorCode::Internal as i32,
                    message: format!("{PANICKED}{}", panic_text(error)),
                })),
            },
        }
    })
}

impl Relay {
    fn engine(&self) -> Option<&Engine> {
        self.0.get()
    }
}

/// The answer of `Relay` before its engine is there: no connection exists yet then.
fn not_started<T: Send + 'static>() -> Boxed<Result<T, EngineError>> {
    Box::pin(async { Err(EngineError::not_found("the engine of the test is not started")) })
}

impl Upper for Relay {
    fn takes(&self, command: &pb::Command, local: bool) -> bool {
        self.engine().is_some_and(|engine| Upper::takes(engine, command, local))
    }

    fn beside(&self, command: &pb::Command) -> bool {
        self.engine().is_some_and(|engine| Upper::beside(engine, command))
    }

    fn execute(&self, command: pb::Command, local: bool) -> Boxed<pb::CommandResult> {
        match self.engine() {
            Some(engine) => caught(command.command_id.clone(), Upper::execute(engine, command, local)),
            None => caught(
                command.command_id.clone(),
                Box::pin(async { panic!("the engine of the test is not started") }),
            ),
        }
    }

    fn refresh(&self) -> Boxed<()> {
        match self.engine() {
            Some(engine) => Upper::refresh(engine),
            None => Box::pin(async {}),
        }
    }

    fn watch_git(&self, workspace_id: String) -> Boxed<Result<watch::Receiver<pb::GitState>, EngineError>> {
        match self.engine() {
            Some(engine) => Upper::watch_git(engine, workspace_id),
            None => not_started(),
        }
    }

    fn watch_session(
        &self,
        chat_id: String,
        position: Option<pb::Position>,
        lagged: bool,
    ) -> Boxed<Result<SessionSubscription, EngineError>> {
        match self.engine() {
            Some(engine) => Upper::watch_session(engine, chat_id, position, lagged),
            None => not_started(),
        }
    }

    fn forward_target(&self, workspace_id: String, port: u16) -> Boxed<Result<Vec<SocketAddr>, EngineError>> {
        match self.engine() {
            Some(engine) => Upper::forward_target(engine, workspace_id, port),
            None => not_started(),
        }
    }

    fn execute_from(&self, command: pb::Command, caller: &Caller) -> Boxed<pb::CommandResult> {
        match self.engine() {
            Some(engine) => caught(command.command_id.clone(), Upper::execute_from(engine, command, caller)),
            None => caught(
                command.command_id.clone(),
                Box::pin(async { panic!("the engine of the test is not started") }),
            ),
        }
    }

    fn watch_device(&self, caller: &Caller) -> Boxed<Result<DeviceSubscription, EngineError>> {
        let Some(engine) = self.engine() else { return not_started() };
        let watch = Upper::watch_device(engine, caller);
        Box::pin(async move {
            match tokio::spawn(watch).await {
                Ok(subscription) => subscription,
                Err(error) => Err(EngineError::internal(
                    "the device stream",
                    format!("{PANICKED}{}", panic_text(error)),
                )),
            }
        })
    }

    fn connection_closed(&self, caller: &Caller) {
        if let Some(engine) = self.engine() {
            Upper::connection_closed(engine, caller)
        }
    }
}

/// A world with both listeners of `pitwall_net` in front of its engine.
struct Net {
    w: P4World,
    _socket_dir: tempfile::TempDir,
    socket: PathBuf,
    ws: SocketAddr,
    devices: DeviceStore,
    _stopping: watch::Sender<bool>,
}

impl Net {
    async fn new() -> Net {
        Net::of_role(EngineRole::Host).await
    }

    /// A world of this role whose engine sits behind a `Relay`.
    async fn of_role(role: EngineRole) -> Net {
        let slot = Arc::new(OnceLock::new());
        let relay = Relay(slot.clone());
        let w = P4World::build(support::short_waits(), role, move |registry| registry.set_upper(Arc::new(relay))).await;
        let _ = slot.set(w.engine.clone());
        Net::over(w).await
    }

    async fn over(w: P4World) -> Net {
        // A short path: a socket path has a small limit.
        let socket_dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
        let socket = socket_dir.path().join("s");
        let devices = DeviceStore::open(&w.paths().devices_file()).expect("the device store");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: BUILD.into(),
            devices: devices.clone(),
            registry: w.registry.clone(),
            stopping: stopped,
        };
        let listener = LocalListener::bind(&socket).expect("the local socket");
        let local_host = host.clone();
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local test client".into(), Via::Local, local_host.clone()));
            }
        });
        let ws = ws::listen_on_loopback_for_tests(Owner, host).await.expect("the WebSocket");
        Net {
            w,
            _socket_dir: socket_dir,
            socket,
            ws,
            devices,
            _stopping: stopping,
        }
    }

    fn credentials(&self, device_id: &str) -> Credentials {
        Credentials {
            device_id: device_id.to_string(),
            token: self.devices.issue(device_id, "test").expect("a token"),
            build: BUILD.into(),
        }
    }

    async fn local(&self, device_id: &str) -> Client {
        Client::connect_local(&self.socket, &self.credentials(device_id))
            .await
            .expect("connect")
    }

    async fn web(&self, device_id: &str) -> Client {
        let url = format!("ws://{}{}", self.ws, ws::SOCKET_PATH);
        Client::connect_ws(&url, &self.credentials(device_id)).await.expect("connect")
    }

    async fn cli(&self) -> Client {
        self.local(CLI_DEVICE_ID).await
    }
}

/// Sends one command and gives its result.
async fn command(client: &mut Client, body: Body) -> Result<Outcome, pb::Error> {
    let result = tokio::time::timeout(PATIENCE, client.command(body))
        .await
        .expect("a result in time")
        .expect("the connection");
    match result.result.expect("a result") {
        Outcome::Error(error) if error.message.starts_with(PANICKED) => panic!("{}", error.message),
        Outcome::Error(error) => Err(error),
        outcome => Ok(outcome),
    }
}

/// The command must be refused by the guard of the device `cli`.
async fn use_the_app(client: &mut Client, body: Body) {
    let what = format!("{:?}", std::mem::discriminant(&body));
    let error = command(client, body).await.expect_err("refused");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, USE_THE_APP),
        "{what}"
    );
}

/// The next message of the host that `pick` takes.
async fn next_message<T>(client: &mut Client, what: &str, pick: impl Fn(FromHost) -> Option<T>) -> T {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, client.next()).await {
            Ok(Ok(Some(Incoming::Message(pb::HostMessage { body: Some(body) })))) => {
                if let Some(found) = pick(body) {
                    return found;
                }
            }
            Ok(Ok(Some(_))) => {}
            other => panic!("no {what}: {other:?}"),
        }
    }
}

/// Sends a command with no wait for its result; gives its ID.
async fn send(client: &mut Client, body: Body) -> String {
    let command_id = new_id();
    let message = pb::ClientMessage {
        body: Some(pb::client_message::Body::Command(pb::Command {
            command_id: command_id.clone(),
            body: Some(body),
        })),
    };
    client.send_frame(encode_client(&message).expect("a frame")).await.expect("send");
    command_id
}

fn hub_body(chat_id: &str, message: &Value) -> Body {
    P4World::hub_call(chat_id, message)
}

/// An echo server READY, a chat, and the hub name of its tool.
async fn echo_ready(w: &P4World, env_names: &[&str], args: &[&str]) -> pb::McpServer {
    let made = w.upsert_server(P4World::echo_server("echo", env_names, args)).await;
    w.wait_server(&made.server_id, State::Ready).await
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_snapshot_has_part4_lists() {
    let w = P4World::new().await;
    for name in ["zeta", "alpha"] {
        let server = pb::McpServer {
            enabled: false,
            ..P4World::echo_server(name, &[], &[])
        };
        w.upsert_server(server).await;
    }
    let organization_id = w.organization();
    for (name, family) in [("writer", "opencode"), ("reviewer", "claude"), ("checker", "claude")] {
        let subagent = pb::SubAgent {
            subagent_id: new_id(),
            organization_id: organization_id.clone(),
            name: name.to_string(),
            family: family.to_string(),
            description: "Checks things.".to_string(),
            prompt: "A long prompt.".to_string(),
            ..Default::default()
        };
        let upsert = Body::UpsertSubagent(pb::UpsertSubAgent { subagent: Some(subagent) });
        assert!(matches!(w.run(upsert).await, Ok(Outcome::Subagent(_))));
    }
    for name in ["beta", "Alpha"] {
        let register = Body::RegisterDevice(pb::RegisterDevice { name: name.to_string() });
        assert!(matches!(
            w.exec(&support::device(&new_id()), register).await,
            Ok(Outcome::Device(_))
        ));
    }
    let snapshot = w.host().snapshot;
    let servers: Vec<&str> = snapshot.mcp_servers.iter().map(|s| s.name.as_str()).collect();
    assert_eq!(servers, ["alpha", "zeta"]);
    let subagents: Vec<(&str, &str)> = snapshot.subagents.iter().map(|s| (s.family.as_str(), s.name.as_str())).collect();
    assert_eq!(subagents, [("claude", "checker"), ("claude", "reviewer"), ("opencode", "writer")]);
    assert!(snapshot.subagents.iter().all(|s| s.prompt.is_empty()), "a prompt in the snapshot");
    let devices: Vec<&str> = snapshot.devices.iter().map(|d| d.name.as_str()).collect();
    assert_eq!(devices, ["Alpha", "beta"]);
    w.stop().await;
}

/// The request ID of the first engine question of the chat that is not resolved.
async fn engine_question(w: &P4World, chat_id: &str) -> String {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let events = w.events(chat_id).await;
        let resolved: Vec<String> = events
            .iter()
            .filter_map(|e| match &e.body {
                Some(EventBody::ApprovalResolved(done)) => Some(done.request_id.clone()),
                _ => None,
            })
            .collect();
        let open = events.iter().find_map(|e| match &e.body {
            Some(EventBody::ApprovalRequested(asked)) if asked.request_id.starts_with("hub-") && !resolved.contains(&asked.request_id) => {
                Some(asked.request_id.clone())
            }
            _ => None,
        });
        if let Some(open) = open {
            return open;
        }
        assert!(Instant::now() < deadline, "no engine question");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

fn answer_body(chat_id: &str, request_id: &str, decision: ApprovalOption) -> Body {
    Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat_id.to_string(),
        request_id: request_id.to_string(),
        decision: decision as i32,
        message: String::new(),
        choice_id: String::new(),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_hub_call_runs_beside() {
    let net = Net::new().await;
    let w = &net.w;
    w.ask_mode("claude").await;
    echo_ready(w, &[], &[]).await;
    let (_, chat_id) = w.held_chat("plain").await;
    let mut agent = net.cli().await;
    let waits = send(
        &mut agent,
        hub_body(&chat_id, &tools_call(json!(1), "echo__echo", json!({ "expect": "x" }))),
    )
    .await;
    let request_id = engine_question(w, &chat_id).await;
    // A later command of the same connection answers while the call waits.
    let later = send(
        &mut agent,
        hub_body(&chat_id, &json!({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})),
    )
    .await;
    let first = next_message(&mut agent, "a result", |body| match body {
        FromHost::CommandResult(result) => Some(result),
        _ => None,
    })
    .await;
    assert_eq!(first.command_id, later, "the waiting call held the connection");
    assert!(matches!(
        w.run(answer_body(&chat_id, &request_id, ApprovalOption::AllowOnce)).await,
        Ok(Outcome::Done(_))
    ));
    let second = next_message(&mut agent, "a result", |body| match body {
        FromHost::CommandResult(result) => Some(result),
        _ => None,
    })
    .await;
    assert_eq!(second.command_id, waits);
    match second.result {
        Some(Outcome::HubReply(reply)) => {
            let reply: Value = serde_json::from_str(&reply.reply).expect("JSON");
            assert_eq!(result_text(&reply), ("wrong".to_string(), false));
        }
        other => panic!("hub_call: {other:?}"),
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_cli_cannot_answer_an_engine_question() {
    let net = Net::new().await;
    let w = &net.w;
    w.ask_mode("claude").await;
    echo_ready(w, &[], &[]).await;
    let (_, chat_id) = w.held_chat("plain").await;
    let mut agent = net.cli().await;
    let mut cli = net.cli().await;
    let waits = send(
        &mut agent,
        hub_body(&chat_id, &tools_call(json!(1), "echo__echo", json!({ "expect": "x" }))),
    )
    .await;
    let request_id = engine_question(w, &chat_id).await;
    for decision in [ApprovalOption::AllowOnce, ApprovalOption::AllowAlways, ApprovalOption::Deny] {
        use_the_app(&mut cli, answer_body(&chat_id, &request_id, decision)).await;
    }
    assert_eq!(w.read_chat(&chat_id).await.pending_approvals, 1, "the question was answered");
    // The app answers it, over the local socket.
    let mut app = net.local(&new_id()).await;
    assert!(matches!(
        command(&mut app, answer_body(&chat_id, &request_id, ApprovalOption::Deny)).await,
        Ok(Outcome::Done(_))
    ));
    let result = next_message(&mut agent, "the reply", |body| match body {
        FromHost::CommandResult(result) if result.command_id == waits => Some(result),
        _ => None,
    })
    .await;
    assert!(matches!(result.result, Some(Outcome::HubReply(_))));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_cli_cannot_change_the_tools() {
    let net = Net::new().await;
    let w = &net.w;
    let server = w
        .upsert_server(pb::McpServer {
            enabled: false,
            ..P4World::echo_server("echo", &["TOKEN"], &[])
        })
        .await;
    let organization_id = w.organization();
    let marker = new_id();
    let mut cli = net.cli().await;
    let id = server.server_id.clone();
    let bodies = vec![
        Body::UpsertMcpServer(pb::UpsertMcpServer {
            server: Some(P4World::echo_server("other", &[], &[])),
        }),
        Body::RemoveMcpServer(pb::RemoveMcpServer { server_id: id.clone() }),
        Body::SetMcpSecret(pb::SetMcpSecret {
            server_id: id.clone(),
            slot: "env:TOKEN".into(),
            value: marker.clone(),
            seen_target: String::new(),
        }),
        Body::BeginMcpLogin(pb::BeginMcpLogin {
            server_id: id.clone(),
            redirect_port: 4567,
        }),
        Body::FinishMcpLogin(pb::FinishMcpLogin {
            server_id: id.clone(),
            flow_id: new_id(),
            code: "c".into(),
            state: "s".into(),
            error: String::new(),
        }),
        Body::ReconnectMcpServer(pb::ReconnectMcpServer { server_id: id.clone() }),
        Body::SetToolState(pb::SetToolState {
            organization_id: organization_id.clone(),
            workspace_id: String::new(),
            key: "hub:echo__echo".into(),
            state: ToolState::Always as i32,
        }),
        Body::UpsertSubagent(pb::UpsertSubAgent {
            subagent: Some(pb::SubAgent {
                subagent_id: new_id(),
                organization_id: organization_id.clone(),
                name: "x".into(),
                family: "claude".into(),
                description: "d".into(),
                prompt: "p".into(),
                ..Default::default()
            }),
        }),
        Body::RemoveSubagent(pb::RemoveSubAgent { subagent_id: new_id() }),
    ];
    for body in bodies {
        use_the_app(&mut cli, body).await;
    }
    // Nothing changed.
    assert_eq!(w.stored(|s| s.mcp_servers()).len(), 1);
    assert!(w.stored(|s| s.tool_states()).is_empty());
    assert!(w.stored(|s| s.subagents()).is_empty());
    assert!(
        !std::fs::read_to_string(w.root().join("state/secrets/secrets.json"))
            .unwrap_or_default()
            .contains(&marker)
    );
    // What changes nothing stays open to it: the answer is the command's own.
    let error = command(&mut cli, Body::ListChatTools(pb::ListChatTools { chat_id: new_id() }))
        .await
        .expect_err("no chat");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    let error = command(&mut cli, Body::ReadSubagent(pb::ReadSubAgent { subagent_id: new_id() }))
        .await
        .expect_err("none");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    // The app may.
    let mut app = net.local(&new_id()).await;
    let set = Body::SetToolState(pb::SetToolState {
        organization_id,
        workspace_id: String::new(),
        key: "server:echo".into(),
        state: ToolState::Off as i32,
    });
    assert!(matches!(command(&mut app, set).await, Ok(Outcome::Done(_))));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_device_commands_only_on_websocket() {
    let net = Net::new().await;
    let device_id = new_id();
    let mut local = net.local(&device_id).await;
    let answer = || {
        Body::AnswerDeviceRun(pb::AnswerDeviceRun {
            request_id: new_id(),
            decision: pb::DeviceDecision::Deny as i32,
            result: None,
        })
    };
    for body in [
        Body::RegisterDevice(pb::RegisterDevice { name: "studio".into() }),
        Body::UnregisterDevice(pb::UnregisterDevice {}),
        answer(),
    ] {
        let error = command(&mut local, body).await.expect_err("the local socket");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    }
    // The `device` stream on the local socket.
    local.subscribe(3, &StreamName::Device, None).await.expect("subscribe");
    let refused = next_message(&mut local, "stream_error", |body| match body {
        FromHost::StreamError(error) if error.handle == 3 => Some(error),
        _ => None,
    })
    .await;
    assert!(refused.ended);
    assert_eq!(refused.error.expect("an error").code, ErrorCode::FailedPrecondition as i32);
    // The same device over the WebSocket.
    let mut web = net.web(&device_id).await;
    match command(&mut web, Body::RegisterDevice(pb::RegisterDevice { name: "studio".into() })).await {
        Ok(Outcome::Device(device)) => assert_eq!(device.device_id, device_id),
        other => panic!("register_device: {other:?}"),
    }
    web.subscribe(4, &StreamName::Device, None).await.expect("subscribe");
    let reset = next_message(&mut web, "resume_reset", |body| match body {
        FromHost::ResumeReset(reset) if reset.handle == 4 => Some(reset),
        _ => None,
    })
    .await;
    assert_eq!(reset.reason, ResetReason::SnapshotOnly as i32);
    assert!(
        matches!(reset.state, Some(pb::resume_reset::State::Device(ref d)) if d.pending.is_empty()),
        "{reset:?}"
    );
    assert!(
        matches!(command(&mut web, answer()).await, Ok(Outcome::Done(_))),
        "an unknown request is done"
    );
    assert!(matches!(
        command(&mut web, Body::UnregisterDevice(pb::UnregisterDevice {})).await,
        Ok(Outcome::Done(_))
    ));
    let ended = next_message(&mut web, "stream_error", |body| match body {
        FromHost::StreamError(error) if error.handle == 4 => Some(error),
        _ => None,
    })
    .await;
    assert!(ended.ended);
    let error = ended.error.expect("an error");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "The device tool is off for this device.")
    );
    net.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_run_device_command_only_on_local() {
    let run = || {
        Body::RunDeviceCommand(pb::RunDeviceCommand {
            command: "echo ran-it".into(),
            cwd: String::new(),
            timeout_s: 10,
        })
    };
    // An engine of the role `host` refuses it, even from the app on its local socket.
    let host = Net::new().await;
    let mut app = host.local(&new_id()).await;
    let error = command(&mut app, run()).await.expect_err("a host engine");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    host.w.stop().await;
    // A Local engine: only the app, only on the local socket.
    let net = Net::of_role(EngineRole::Local).await;
    assert_eq!(net.w.role, EngineRole::Local);
    let mut web = net.web(&new_id()).await;
    let error = command(&mut web, run()).await.expect_err("the WebSocket");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    let mut cli = net.cli().await;
    let error = command(&mut cli, run()).await.expect_err("the device cli");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    let mut app = net.local(&new_id()).await;
    match command(&mut app, run()).await {
        Ok(Outcome::DeviceRunResult(result)) => {
            assert_eq!(result.exit_code, Some(0));
            assert!(result.output.contains("ran-it"), "{result:?}");
        }
        other => panic!("run_device_command: {other:?}"),
    }
    net.w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_start_connects_enabled_servers() {
    let mut w = P4World::new().await;
    let off_argv = w.top.join("off-argv.json");
    let on = echo_ready(&w, &[], &[]).await;
    let off = w
        .upsert_server(pb::McpServer {
            enabled: false,
            ..P4World::echo_server("quiet", &[], &["--argv", off_argv.to_str().expect("UTF-8")])
        })
        .await;
    w.restart().await;
    // No command: the start connects it.
    w.wait_server(&on.server_id, State::Ready).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let snapshot = w.host().snapshot;
    let quiet = snapshot
        .mcp_servers
        .iter()
        .find(|s| s.server_id == off.server_id)
        .expect("in the snapshot");
    assert_eq!(quiet.state, State::Off as i32);
    assert!(!off_argv.exists(), "a server that is off started");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_corrupt_secrets_file_still_starts() {
    let mut w = P4World::new().await;
    let made = w.upsert_server(P4World::echo_server("echo", &["TOKEN"], &[])).await;
    w.set_secret(&made.server_id, "env:TOKEN", "value").await;
    w.wait_server(&made.server_id, State::Ready).await;
    w.stop().await;
    let path = w.root().join("state/secrets/secrets.json");
    std::fs::write(&path, "{").expect("write");
    w.restart().await;
    // The engine answers, and the server lacks its secret.
    let workspace = w.workspace("plain").await;
    assert!(!workspace.workspace_id.is_empty());
    let server = w.wait_server(&made.server_id, State::Failed).await;
    assert_eq!(server.error, "A secret is missing: env:TOKEN.");
    assert_eq!(std::fs::read_to_string(&path).expect("read"), "{", "the file changed");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_delete_workspace_removes_its_tool_rows() {
    let w = EngineWorld::new("exit 1").await;
    let gone = work(&w).await;
    let organization_id = gone.project.organization_id.clone();
    let set = |workspace_id: &str, key: &str| {
        Body::SetToolState(pb::SetToolState {
            organization_id: organization_id.clone(),
            workspace_id: workspace_id.to_string(),
            key: key.to_string(),
            state: ToolState::Off as i32,
        })
    };
    for body in [
        set(gone.id(), "builtin:claude:WebSearch"),
        set(gone.id(), "hub:run_agent"),
        set("", "builtin:claude:Bash"),
    ] {
        assert!(matches!(w.run(body).await, Ok(Outcome::Done(_))));
    }
    archive_keeping_all(&w, gone.id()).await;
    delete(&w, gone.id(), &gone.workspace.name).await.expect("deleted");
    let rows = w.store.lock().expect("lock").tool_states().expect("the store");
    let left: Vec<(&str, &str)> = rows.iter().map(|r| (r.workspace_id.as_str(), r.key.as_str())).collect();
    assert_eq!(left, [("", "builtin:claude:Bash")], "the rows of the workspace stay");
}

/// Code check 3, finding 11: `remove_project` of a plain folder removes its
/// one workspace, and the tool rows of that workspace go with it (4.2 rule
/// 3). The old code removed only the workspace row; its tool rows stayed.
#[tokio::test(flavor = "multi_thread")]
async fn e419_remove_project_removes_its_tool_rows() {
    let w = P4World::new().await;
    let workspace = w.workspace("plain").await;
    let organization_id = w.organization();
    for (workspace_id, key) in [
        (workspace.workspace_id.as_str(), "builtin:claude:WebSearch"),
        ("", "builtin:claude:Bash"),
    ] {
        let set = Body::SetToolState(pb::SetToolState {
            organization_id: organization_id.clone(),
            workspace_id: workspace_id.to_string(),
            key: key.to_string(),
            state: ToolState::Off as i32,
        });
        assert!(matches!(w.run(set).await, Ok(Outcome::Done(_))));
    }
    let remove = Body::RemoveProject(pb::RemoveProject {
        project_id: workspace.project_id.clone(),
    });
    assert!(matches!(w.run(remove).await, Ok(Outcome::Done(_))));
    let rows = w.stored(|s| s.tool_states());
    let left: Vec<(&str, &str)> = rows.iter().map(|r| (r.workspace_id.as_str(), r.key.as_str())).collect();
    assert_eq!(left, [("", "builtin:claude:Bash")], "the rows of the workspace stay");
    w.stop().await;
}

/// Code check 3, finding 10: the snapshot of the start is made before the
/// protected store is open, so it has no `secrets_set`. The start then sends
/// `mcp_server_upserted` with the slots. The old start wrote them into the
/// snapshot with no event: a client that subscribed in between kept "not
/// set" for a server that is off.
#[tokio::test(flavor = "multi_thread")]
async fn e419_start_sends_the_slots_of_a_server() {
    let mut w = P4World::new().await;
    let made = w
        .upsert_server(pb::McpServer {
            enabled: false,
            ..P4World::echo_server("quiet", &["TOKEN"], &[])
        })
        .await;
    w.set_secret(&made.server_id, "env:TOKEN", "value").await;
    // A subscriber of the new engine from before its start, as a client that
    // came between the snapshot and the open of the protected store.
    let early = Arc::new(std::sync::Mutex::new(None));
    let slot = early.clone();
    w.restart_with(move |registry| {
        *slot.lock().expect("lock") = Some(registry.subscribe_host());
    })
    .await;
    let mut host = early.lock().expect("lock").take().expect("subscribed before the start");
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, host.events.recv()).await {
            Ok(Ok((_, pb::host_event::Event::McpServerUpserted(server)))) if server.server_id == made.server_id => {
                assert_eq!(server.secrets_set, ["env:TOKEN"]);
                break;
            }
            Ok(Ok(_)) => {}
            Ok(Err(error)) => panic!("the host events: {error}"),
            Err(_) => panic!("no mcp_server_upserted with the slots of the server"),
        }
    }
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_set_secret_debug_hides_value() {
    let marker = format!("marker-{}", new_id());
    let set = pb::SetMcpSecret {
        server_id: new_id(),
        slot: "header".into(),
        value: marker.clone(),
        seen_target: String::new(),
    };
    let whole = pb::Command {
        command_id: new_id(),
        body: Some(Body::SetMcpSecret(set.clone())),
    };
    for text in [format!("{set:?}"), format!("{whole:?}"), format!("{whole:#?}")] {
        assert!(!text.contains(&marker), "{text}");
        assert!(text.contains(&format!("{} bytes", marker.len())), "{text}");
    }
    // The errors of a refused `set_mcp_secret`.
    let net = Net::new().await;
    let made = net
        .w
        .upsert_server(pb::McpServer {
            enabled: false,
            ..P4World::echo_server("echo", &["TOKEN"], &[])
        })
        .await;
    let mut cli = net.cli().await;
    let mut app = net.local(&new_id()).await;
    for (from_cli, slot) in [(true, "env:TOKEN"), (false, "header"), (false, "env:NOPE")] {
        let client = if from_cli { &mut cli } else { &mut app };
        let body = Body::SetMcpSecret(pb::SetMcpSecret {
            server_id: made.server_id.clone(),
            slot: slot.to_string(),
            value: marker.clone(),
            seen_target: String::new(),
        });
        let error = command(client, body).await.expect_err("refused");
        assert!(!format!("{error:?}").contains(&marker), "{error:?}");
    }
    net.w.stop().await;
}

/// Every file under `folder`, but those under `skip`.
fn files(folder: &Path, skip: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(folder) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.starts_with(skip) {
            continue;
        }
        match entry.file_type() {
            Ok(kind) if kind.is_dir() => files(&path, skip, out),
            Ok(kind) if kind.is_file() => out.push(path),
            _ => {}
        }
    }
}

fn holds(haystack: &[u8], needle: &[u8]) -> bool {
    haystack.windows(needle.len()).any(|window| window == needle)
}

#[tokio::test(flavor = "multi_thread")]
async fn e419_secret_never_leaves() {
    support::log_capture();
    let net = Net::new().await;
    let w = &net.w;
    let marker = format!("m{}", new_id().replace('-', ""));
    let argv = w.top.join("argv.json");
    let site = HttpServer::start(mcp_handler("x-key", marker.clone(), false)).await;
    // The app adds both servers and sets the marker as their secrets.
    let mut app = net.local(&new_id()).await;
    let stdio = P4World::echo_server("echo", &["TOKEN"], &["--argv", argv.to_str().expect("UTF-8")]);
    let web = pb::McpServer {
        server_id: new_id(),
        name: "web".into(),
        transport: McpTransport::Http as i32,
        url: site.url("/mcp"),
        auth: McpAuth::Header as i32,
        header_name: "X-Key".into(),
        enabled: true,
        ..Default::default()
    };
    let mut got: Vec<Vec<u8>> = Vec::new();
    for server in [stdio.clone(), web.clone()] {
        let result = command(&mut app, Body::UpsertMcpServer(pb::UpsertMcpServer { server: Some(server) })).await;
        got.push(format!("{result:?}").into_bytes());
    }
    for (server_id, slot) in [(&stdio.server_id, "env:TOKEN"), (&web.server_id, "header")] {
        let body = Body::SetMcpSecret(pb::SetMcpSecret {
            server_id: server_id.clone(),
            slot: slot.into(),
            value: marker.clone(),
            seen_target: String::new(),
        });
        assert!(matches!(command(&mut app, body).await, Ok(Outcome::Done(_))));
    }
    w.wait_server(&stdio.server_id, State::Ready).await;
    w.wait_server(&web.server_id, State::Ready).await;
    let workspace = w.workspace("plain").await;
    let organization_id = w.organization();
    for key in ["hub:echo__echo", "hub:web__echo"] {
        w.set_tool(&organization_id, "", key, ToolState::Always).await;
    }
    let chat_id = w.chat(&workspace.workspace_id).await.chat_id;
    // The app watches the host and the chat.
    app.subscribe(1, &StreamName::Host, None).await.expect("subscribe");
    app.subscribe(2, &StreamName::Session(chat_id.clone()), None)
        .await
        .expect("subscribe");
    // The agent calls both tools with the marker; both say `ok`.
    let mut agent = net.cli().await;
    for hub in ["echo__echo", "web__echo"] {
        let body = hub_body(&chat_id, &tools_call(json!(1), hub, json!({ "expect": marker })));
        match command(&mut agent, body).await {
            Ok(Outcome::HubReply(reply)) => {
                let reply: Value = serde_json::from_str(&reply.reply).expect("JSON");
                assert_eq!(result_text(&reply), ("ok".to_string(), false), "{hub}");
            }
            other => panic!("hub_call: {other:?}"),
        }
    }
    let tools = command(&mut app, Body::ListChatTools(pb::ListChatTools { chat_id: chat_id.clone() })).await;
    got.push(format!("{tools:?}").into_bytes());
    // Every message that the app got, as bytes on the wire.
    while let Ok(Ok(Some(incoming))) = tokio::time::timeout(Duration::from_millis(500), app.next()).await {
        if let Incoming::Message(message) = incoming {
            got.push(message.encode_to_vec());
        }
    }
    w.stop().await;
    for (n, bytes) in got.iter().enumerate() {
        assert!(!holds(bytes, marker.as_bytes()), "message {n} to the client holds the secret");
    }
    // Every file under the root, but the protected store.
    let mut all = Vec::new();
    files(&w.root(), &w.root().join("state/secrets"), &mut all);
    assert!(all.iter().any(|path| path.ends_with("stderr.log")), "no stderr.log: {all:?}");
    for path in all {
        let bytes = std::fs::read(&path).unwrap_or_default();
        assert!(!holds(&bytes, marker.as_bytes()), "{} holds the secret", path.display());
    }
    // The arguments of the server process, and the log of the engine.
    assert!(!std::fs::read_to_string(&argv).expect("the arguments").contains(&marker));
    assert!(!support::log_text().contains(&marker), "the log holds the secret");
}
