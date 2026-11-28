//! Card E48 (lead): the forward endpoint of a host, `/v1/fwd/<workspace_id>/<port>`
//! (CONTRACTS-6.md section 11.2). Each check has a test that fails without
//! it. The engine above is a stand-in that says which ports a workspace
//! has: the real scan is tested in `bastion-work` (`e48_ports.rs`).

use std::collections::HashMap;
use std::net::SocketAddr;
use std::pin::Pin;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use futures_util::{SinkExt, StreamExt};
use bastion_core::limits::{FORWARD_CHUNK_BYTES, FORWARD_CONNECTIONS_MAX, FORWARD_DIAL_TIMEOUT, FORWARDS_MAX, PING_INTERVAL, PING_TIMEOUT};
use bastion_core::{EngineError, Paths};
use bastion_net::conn::Host;
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_net::fwd::{self, FORWARD_PATH, ForwardError, ForwardTo};
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_term::registry::{Registry, RegistryOptions, Upper};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::watch;
use tokio_tungstenite::tungstenite::Message;

const PATIENCE: Duration = Duration::from_secs(60);

struct Fixed(bool);

impl PeerIdentity for Fixed {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        self.0
    }
}

type Answer<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// The engine above: it knows the ports of the workspaces, and counts how
/// often it was asked.
#[derive(Default)]
struct Ports {
    listed: Mutex<HashMap<(String, u16), Vec<SocketAddr>>>,
    asked: AtomicUsize,
}

impl Upper for Ports {
    fn takes(&self, _: &pb::Command, _: bool) -> bool {
        false
    }
    fn beside(&self, _: &pb::Command) -> bool {
        false
    }
    fn execute(&self, command: pb::Command, _: bool) -> Answer<pb::CommandResult> {
        Box::pin(async move {
            pb::CommandResult {
                command_id: command.command_id,
                result: None,
            }
        })
    }
    fn refresh(&self) -> Answer<()> {
        Box::pin(async {})
    }
    fn watch_git(&self, workspace_id: String) -> Answer<Result<watch::Receiver<pb::GitState>, EngineError>> {
        Box::pin(async move { Err(EngineError::not_found(format!("no workspace {workspace_id}"))) })
    }
    fn forward_target(&self, workspace_id: String, port: u16) -> Answer<Result<Vec<SocketAddr>, EngineError>> {
        self.asked.fetch_add(1, Ordering::SeqCst);
        let listed = self.listed.lock().expect("lock").get(&(workspace_id, port)).cloned();
        Box::pin(async move { listed.ok_or_else(|| EngineError::not_found("not a port of the workspace")) })
    }
}

struct TestHost {
    _dir: tempfile::TempDir,
    address: SocketAddr,
    devices: DeviceStore,
    device_id: String,
    token: String,
    ports: Arc<Ports>,
    workspace_id: String,
    stopping: watch::Sender<bool>,
}

impl TestHost {
    async fn start() -> TestHost {
        TestHost::start_with_owner(true).await
    }

    async fn start_with_owner(owner: bool) -> TestHost {
        let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry loads");
        let ports = Arc::new(Ports::default());
        registry.set_upper(ports.clone());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: bastion_core::BUILD.into(),
            devices: devices.clone(),
            registry,
            stopping: stopped,
        };
        let address = ws::listen_on_loopback_for_tests(Fixed(owner), host)
            .await
            .expect("the test listener");
        TestHost {
            _dir: dir,
            address,
            devices,
            device_id,
            token,
            ports,
            workspace_id: new_id(),
            stopping,
        }
    }

    /// Lists `target` as a port of the workspace of this test.
    fn list(&self, target: SocketAddr) {
        self.list_as(target.port(), vec![target]);
    }

    fn list_as(&self, port: u16, targets: Vec<SocketAddr>) {
        self.ports
            .listed
            .lock()
            .expect("lock")
            .insert((self.workspace_id.clone(), port), targets);
    }

    fn asked(&self) -> usize {
        self.ports.asked.load(Ordering::SeqCst)
    }

    fn to(&self, port: u16) -> ForwardTo {
        ForwardTo {
            host: self.address.to_string(),
            workspace_id: self.workspace_id.clone(),
            port,
            device_id: self.device_id.clone(),
            token: self.token.clone(),
        }
    }

    fn path(&self, port: u16) -> String {
        format!("{FORWARD_PATH}/{}/{port}", self.workspace_id)
    }

    fn bearer(&self) -> String {
        format!("Authorization: Bearer {}:{}\r\n", self.device_id, self.token)
    }

    /// The status line of the answer to an upgrade request with these
    /// header lines.
    async fn status(&self, path: &str, headers: &str) -> String {
        let request = format!(
            "GET {path} HTTP/1.1\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n{headers}\r\n"
        );
        let mut stream = TcpStream::connect(self.address).await.expect("connect");
        stream.write_all(request.as_bytes()).await.expect("write");
        let mut answer = vec![0u8; 256];
        let n = tokio::time::timeout(PATIENCE, stream.read(&mut answer))
            .await
            .expect("an answer in time")
            .expect("read");
        String::from_utf8_lossy(&answer[..n]).lines().next().unwrap_or("").to_string()
    }

    fn host_line(&self) -> String {
        format!("Host: {}\r\n", self.address)
    }
}

/// A listener on a loopback port that the system picks.
async fn listener() -> (TcpListener, SocketAddr) {
    let listener = TcpListener::bind(("127.0.0.1", 0)).await.expect("bind");
    let address = listener.local_addr().expect("address");
    (listener, address)
}

/// A port that answers every connection with its own bytes.
async fn echo() -> SocketAddr {
    let (listener, address) = listener().await;
    tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            tokio::spawn(async move {
                let (mut rx, mut tx) = stream.split();
                let _ = tokio::io::copy(&mut rx, &mut tx).await;
            });
        }
    });
    address
}

/// Byte `at` of the test download: a pattern with a long period.
fn pattern(at: usize) -> u8 {
    (at.wrapping_mul(31) ^ (at >> 16)) as u8
}

async fn within<T>(what: &str, future: impl Future<Output = T>) -> T {
    tokio::time::timeout(PATIENCE, future)
        .await
        .unwrap_or_else(|_| panic!("{what} did not happen in time"))
}

/// The next binary message. `None`: the WebSocket ended.
async fn next_data<S>(socket: &mut S) -> Option<Vec<u8>>
where
    S: futures_util::Stream<Item = Result<Message, tokio_tungstenite::tungstenite::Error>> + Unpin,
{
    loop {
        match within("a message of the forward", socket.next()).await {
            Some(Ok(Message::Binary(bytes))) => return Some(bytes.to_vec()),
            Some(Ok(Message::Ping(_) | Message::Pong(_))) => {}
            Some(Ok(Message::Close(_))) | None | Some(Err(_)) => return None,
            Some(Ok(other)) => panic!("a forward sent {other:?}"),
        }
    }
}

/// Reads the WebSocket to its end, so that its pongs go out all the time:
/// the forward then ends for the reason of the test, and not for a missed
/// pong. One limit for the whole wait: a forward that lives on fails here.
async fn ends<S>(socket: &mut S)
where
    S: futures_util::Stream<Item = Result<Message, tokio_tungstenite::tungstenite::Error>> + Unpin,
{
    within("the end of the forward", async {
        loop {
            match socket.next().await {
                Some(Ok(Message::Binary(bytes))) => panic!("{} bytes came through a forward that must end", bytes.len()),
                Some(Ok(Message::Close(_))) | None | Some(Err(_)) => return,
                Some(Ok(_)) => {}
            }
        }
    })
    .await;
}

// ------------------------------------------------------------ the checks

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_good_request_is_upgraded() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let status = host
        .status(&host.path(target.port()), &format!("{}{}", host.host_line(), host.bearer()))
        .await;
    assert!(
        status.contains("101"),
        "the control case must pass, so that the next tests prove something: {status}"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_path_that_is_no_forward_is_not_found() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let id = &host.workspace_id;
    let good = format!("{}{}", host.host_line(), host.bearer());
    for path in [
        "/v1/fwd".to_string(),
        "/v1/fwd/".to_string(),
        format!("/v1/fwd/{id}"),
        format!("/v1/fwd/{id}/"),
        format!("/v1/fwd/{id}/0"),
        format!("/v1/fwd/{id}/65536"),
        format!("/v1/fwd/{id}/080"),
        format!("/v1/fwd/{id}/-1"),
        format!("/v1/fwd/{id}/http"),
        format!("/v1/fwd/{id}/{}/more", target.port()),
        format!("/v1/fwd/{}/{}", id.to_uppercase(), target.port()),
        format!("/v1/fwd/not-an-id/{}", target.port()),
        format!("/v1/fwd/../socket/{}", target.port()),
        format!("/v1/fwd/%ff/{}", target.port()),
        format!("/v1/fwd/{id}/%ff"),
        format!("/v2/fwd/{id}/{}", target.port()),
        format!("/v1/forward/{id}/{}", target.port()),
        format!("/{id}/{}", target.port()),
    ] {
        let status = host.status(&path, &good).await;
        assert!(status.contains("404"), "path {path}: {status}");
        // Check 1b comes first: the same answer with no token.
        let status = host.status(&path, &host.host_line()).await;
        assert!(status.contains("404"), "path {path} with no token: {status}");
    }
    assert_eq!(host.asked(), 0, "no bad path reached the engine");
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_bad_device_or_token_is_403_and_learns_nothing_about_the_ports() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let (id, token) = (&host.device_id, &host.token);
    let other = host.devices.issue(&new_id(), "another device").expect("a token");
    let mut wrong_end = token.clone();
    wrong_end.replace_range(63.., if token.ends_with('0') { "1" } else { "0" });
    let cases = [
        ("no header", String::new()),
        ("a wrong token", format!("Authorization: Bearer {id}:{}\r\n", "0".repeat(64))),
        (
            "a token with a wrong last character",
            format!("Authorization: Bearer {id}:{wrong_end}\r\n"),
        ),
        ("the token of another device", format!("Authorization: Bearer {id}:{other}\r\n")),
        ("an empty token", format!("Authorization: Bearer {id}:\r\n")),
        ("an unknown device", format!("Authorization: Bearer {}:{token}\r\n", new_id())),
        ("no device", format!("Authorization: Bearer {token}\r\n")),
        ("the token only after the colon", format!("Authorization: Bearer :{token}\r\n")),
        ("another scheme", format!("Authorization: Basic {id}:{token}\r\n")),
        ("no scheme", format!("Authorization: {id}:{token}\r\n")),
        (
            "two headers",
            format!("Authorization: Bearer {id}:{token}\r\nAuthorization: Bearer {id}:{token}\r\n"),
        ),
    ];
    // A port that is listed and one that is not get the same answer: 403
    // says nothing about the ports.
    for port in [target.port(), 1] {
        for (what, header) in &cases {
            let status = host.status(&host.path(port), &format!("{}{header}", host.host_line())).await;
            assert!(status.contains("403"), "{what}, port {port}: {status}");
        }
    }
    // The token is never taken from the URL.
    let in_url = format!(
        "{}?device_id={id}&token={token}&authorization=Bearer%20{id}:{token}",
        host.path(target.port())
    );
    let status = host.status(&in_url, &host.host_line()).await;
    assert!(status.contains("403"), "the token in the URL: {status}");
    assert_eq!(host.asked(), 0, "the engine is asked only after the token passed");
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_revoked_device_is_403() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    host.devices.revoke(&host.device_id).expect("revoke");
    let status = host
        .status(&host.path(target.port()), &format!("{}{}", host.host_line(), host.bearer()))
        .await;
    assert!(status.contains("403"), "{status}");
    assert!(matches!(fwd::dial(&host.to(target.port())).await, Err(ForwardError::Refused(403))));
    assert_eq!(host.asked(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_device_cli_is_403_even_with_its_token() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    // The device `cli` exists on this host and its token is right: only
    // the rule "not on the tailnet" refuses it.
    let token = host.devices.issue(CLI_DEVICE_ID, "cli").expect("a token");
    let header = format!("{}Authorization: Bearer {CLI_DEVICE_ID}:{token}\r\n", host.host_line());
    let status = host.status(&host.path(target.port()), &header).await;
    assert!(status.contains("403"), "{status}");
    assert_eq!(host.asked(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_request_with_origin_is_403() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    for origin in ["https://evil.example", "http://localhost:3000", "null"] {
        let headers = format!("{}{}Origin: {origin}\r\n", host.host_line(), host.bearer());
        let status = host.status(&host.path(target.port()), &headers).await;
        assert!(status.contains("403"), "Origin {origin}: {status}");
    }
    assert_eq!(host.asked(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_wrong_host_header_is_403() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let port = host.address.port();
    for name in [
        "evil.example".to_string(),
        format!("evil.example:{port}"),
        "127.0.0.1".to_string(),
        format!("localhost:{port}"),
        format!("127.0.0.1:{}", port.wrapping_add(1)),
    ] {
        let headers = format!("Host: {name}\r\n{}", host.bearer());
        let status = host.status(&host.path(target.port()), &headers).await;
        assert!(status.contains("403"), "Host {name}: {status}");
    }
    // No Host header at all: HTTP/1.1 itself refuses it, or the check does.
    let status = host.status(&host.path(target.port()), &host.bearer()).await;
    assert!(status.contains("403") || status.contains("400"), "no Host: {status}");
    assert_eq!(host.asked(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_peer_that_is_not_the_owner_is_403_even_with_a_token() {
    let host = TestHost::start_with_owner(false).await;
    let target = echo().await;
    host.list(target);
    let status = host
        .status(&host.path(target.port()), &format!("{}{}", host.host_line(), host.bearer()))
        .await;
    assert!(status.contains("403"), "{status}");
    assert_eq!(host.asked(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_port_that_is_not_listed_is_404_and_gets_no_connection() {
    let host = TestHost::start().await;
    // Something listens there, on the loopback of the host. It is no port
    // of the workspace.
    let (outside, address) = listener().await;
    let good = format!("{}{}", host.host_line(), host.bearer());
    let status = host.status(&host.path(address.port()), &good).await;
    assert!(status.contains("404"), "{status}");
    assert!(matches!(fwd::dial(&host.to(address.port())).await, Err(ForwardError::Refused(404))));
    // The port of another workspace is not the port of this one.
    let other = new_id();
    host.ports
        .listed
        .lock()
        .expect("lock")
        .insert((other, address.port()), vec![address]);
    let status = host.status(&host.path(address.port()), &good).await;
    assert!(status.contains("404"), "the port of another workspace: {status}");
    assert_eq!(host.asked(), 3);
    let nobody = tokio::time::timeout(Duration::from_millis(300), outside.accept()).await;
    assert!(nobody.is_err(), "the host connected to a port that is not listed");
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_ports_are_asked_again_at_each_connection() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let mut first = fwd::dial(&host.to(target.port())).await.expect("the first connection");
    assert_eq!(host.asked(), 1);
    // The port leaves the list (its process ended, or left the workspace).
    host.ports.listed.lock().expect("lock").clear();
    assert!(matches!(fwd::dial(&host.to(target.port())).await, Err(ForwardError::Refused(404))));
    assert_eq!(host.asked(), 2);
    // The connection that was open stays.
    first.send(Message::Binary("still here".into())).await.expect("send");
    assert_eq!(next_data(&mut first).await.as_deref(), Some(&b"still here"[..]));
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_listed_port_that_takes_no_connection_is_404() {
    let host = TestHost::start().await;
    let (gone, address) = listener().await;
    drop(gone);
    host.list(address);
    assert!(matches!(fwd::dial(&host.to(address.port())).await, Err(ForwardError::Refused(404))));
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_port_on_ipv6_loopback_only_is_reached() {
    let host = TestHost::start().await;
    let Ok(listener) = TcpListener::bind(("::1", 0)).await else {
        eprintln!("e48: SKIPPED, this machine has no IPv6 loopback");
        return;
    };
    let address = listener.local_addr().expect("address");
    tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            let _ = stream.write_all(b"from v6").await;
        }
    });
    // `127.0.0.1` first, where nothing of the workspace listens, else `[::1]`.
    host.list_as(address.port(), vec![SocketAddr::from(([127, 0, 0, 1], address.port())), address]);
    let mut socket = fwd::dial(&host.to(address.port())).await.expect("the forward");
    assert_eq!(next_data(&mut socket).await.as_deref(), Some(&b"from v6"[..]));
}

// --------------------------------------------------------------- the bytes

#[tokio::test(flavor = "multi_thread")]
async fn e48_bytes_go_both_ways_as_binary_messages_of_one_chunk_at_most() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let socket = fwd::dial(&host.to(target.port())).await.expect("the forward");
    // 1 MiB up, in messages of one chunk, and the same bytes come back.
    let sent: Vec<u8> = (0..1024 * 1024).map(pattern).collect();
    let (mut tx, mut rx) = socket.split();
    let upload = sent.clone();
    let writer = tokio::spawn(async move {
        for chunk in upload.chunks(FORWARD_CHUNK_BYTES) {
            tx.send(Message::Binary(chunk.to_vec().into())).await.expect("send");
        }
        tx
    });
    let mut back = Vec::new();
    while back.len() < sent.len() {
        let message = next_data(&mut rx).await.expect("the echo");
        assert!(message.len() <= FORWARD_CHUNK_BYTES, "a message of {} bytes", message.len());
        back.extend(message);
    }
    assert!(back == sent, "the echo is not what was sent");
    drop(writer.await.expect("the writer"));
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_download_of_50_mb_waits_for_its_reader_and_arrives_whole() {
    const SIZE: usize = 50 * 1024 * 1024;
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    let written = Arc::new(AtomicUsize::new(0));
    let counter = written.clone();
    tokio::spawn(async move {
        let (mut stream, _) = listener.accept().await.expect("accept");
        let mut at = 0;
        while at < SIZE {
            let piece: Vec<u8> = (at..(at + 64 * 1024).min(SIZE)).map(pattern).collect();
            if stream.write_all(&piece).await.is_err() {
                return;
            }
            at += piece.len();
            counter.store(at, Ordering::SeqCst);
        }
    });
    host.list(address);
    let mut socket = fwd::dial(&host.to(address.port())).await.expect("the forward");
    // The client reads nothing. The port can write what the buffers of the
    // system take and one chunk in the host, and then it waits: when the
    // count stands still, it is far from the whole download. A host that
    // queues the download would take all of it.
    let mut last = (0, Instant::now());
    let started = Instant::now();
    loop {
        tokio::time::sleep(Duration::from_millis(100)).await;
        let now = written.load(Ordering::SeqCst);
        if now != last.0 {
            last = (now, Instant::now());
        } else if last.1.elapsed() > Duration::from_secs(2) {
            break;
        }
        assert!(started.elapsed() < PATIENCE, "the port never stopped writing");
    }
    assert!(
        last.0 < SIZE / 2,
        "the port wrote {} bytes of {SIZE} to a forward whose client reads nothing",
        last.0
    );
    // Now the client reads: every byte arrives, in order, and then the end.
    let mut at = 0;
    while let Some(message) = next_data(&mut socket).await {
        assert!(message.len() <= FORWARD_CHUNK_BYTES);
        assert!(
            message.iter().enumerate().all(|(i, byte)| *byte == pattern(at + i)),
            "wrong bytes after {at}"
        );
        at += message.len();
    }
    assert_eq!(at, SIZE, "the download ended early");
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_when_the_port_ends_every_byte_arrives_and_then_the_websocket_closes() {
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    tokio::spawn(async move {
        let (mut stream, _) = listener.accept().await.expect("accept");
        let all: Vec<u8> = (0..300_000).map(pattern).collect();
        stream.write_all(&all).await.expect("write");
        // Dropped here: the port closed the connection.
    });
    host.list(address);
    let mut socket = fwd::dial(&host.to(address.port())).await.expect("the forward");
    let mut got = Vec::new();
    let mut closed = false;
    while let Some(message) = within("the end", socket.next()).await {
        match message {
            Ok(Message::Binary(bytes)) => got.extend(bytes),
            Ok(Message::Close(_)) => closed = true,
            Ok(_) => {}
            Err(error) => panic!("the forward ended with an error and no close: {error}"),
        }
    }
    assert_eq!(got.len(), 300_000);
    assert!(got.iter().enumerate().all(|(i, byte)| *byte == pattern(i)));
    assert!(closed, "the host sent no close frame");
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_when_the_client_ends_every_byte_arrives_and_then_the_port_is_closed() {
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    host.list(address);
    let mut socket = fwd::dial(&host.to(address.port())).await.expect("the forward");
    let (mut stream, _) = within("the connection to the port", listener.accept()).await.expect("accept");
    let all: Vec<u8> = (0..300_000).map(pattern).collect();
    for chunk in all.chunks(FORWARD_CHUNK_BYTES) {
        socket.send(Message::Binary(chunk.to_vec().into())).await.expect("send");
    }
    socket.close(None).await.expect("close");
    let mut got = Vec::new();
    within("the end of the connection to the port", stream.read_to_end(&mut got))
        .await
        .expect("a clean end, not a reset");
    assert!(got == all, "{} bytes of {} arrived", got.len(), all.len());
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_client_that_goes_away_closes_the_connection_to_the_port() {
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    host.list(address);
    let socket = fwd::dial(&host.to(address.port())).await.expect("the forward");
    let (mut stream, _) = within("the connection to the port", listener.accept()).await.expect("accept");
    // No close frame: the TCP connection of the WebSocket just ends.
    drop(socket);
    let mut rest = Vec::new();
    let _ = within("the end of the connection to the port", stream.read_to_end(&mut rest)).await;
    assert!(rest.is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_message_over_one_chunk_or_a_text_message_ends_the_forward() {
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    host.list(address);
    for bad in [
        Message::Binary(vec![7u8; FORWARD_CHUNK_BYTES + 1].into()),
        Message::Text("GET / HTTP/1.1".into()),
    ] {
        // This client has no limit of its own, as an app with a fault.
        let mut request = tokio_tungstenite::tungstenite::client::IntoClientRequest::into_client_request(format!(
            "ws://{}{}",
            host.address,
            host.path(address.port())
        ))
        .expect("a request");
        request.headers_mut().insert(
            "Authorization",
            format!("Bearer {}:{}", host.device_id, host.token).parse().expect("a header"),
        );
        let (mut socket, _) = tokio_tungstenite::connect_async(request).await.expect("the forward");
        let (mut stream, _) = within("the connection to the port", listener.accept()).await.expect("accept");
        socket.send(bad).await.expect("send");
        // The forward ends, and not one byte of the message reaches the port.
        ends(&mut socket).await;
        let mut got = Vec::new();
        let _ = within("the end of the connection to the port", stream.read_to_end(&mut got)).await;
        assert!(got.is_empty(), "{} bytes of a bad message reached the port", got.len());
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_stop_of_the_engine_ends_the_forward() {
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    host.list(address);
    let mut socket = fwd::dial(&host.to(address.port())).await.expect("the forward");
    let (mut stream, _) = within("the connection to the port", listener.accept()).await.expect("accept");
    host.stopping.send(true).expect("the stop");
    ends(&mut socket).await;
    let mut rest = Vec::new();
    let _ = within("the end of the connection to the port", stream.read_to_end(&mut rest)).await;
}

// -------------------------------------------------------------- the pings

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_host_pings_and_ends_a_forward_whose_client_sends_no_pong() {
    let host = TestHost::start().await;
    let (listener, address) = listener().await;
    host.list(address);
    // A client that reads: it sees a ping in each interval, and its
    // library answers, so its forward lives past the timeout.
    let mut alive = fwd::dial(&host.to(address.port())).await.expect("the forward");
    let (mut alive_port, _) = within("the connection to the port", listener.accept()).await.expect("accept");
    // A client that never reads: no pong ever leaves it.
    let silent = fwd::dial(&host.to(address.port())).await.expect("the forward");
    let (mut silent_port, _) = within("the connection to the port", listener.accept()).await.expect("accept");
    let started = Instant::now();

    let pings = tokio::spawn(async move {
        let mut pings = 0;
        while started.elapsed() < PING_TIMEOUT + PING_INTERVAL {
            match tokio::time::timeout(Duration::from_millis(200), alive.next()).await {
                Ok(Some(Ok(Message::Ping(_)))) => pings += 1,
                Ok(Some(Ok(_))) | Err(_) => {}
                Ok(other) => panic!("the forward of a client that answers ended: {other:?}"),
            }
        }
        (pings, alive)
    });
    let mut rest = Vec::new();
    let _ = tokio::time::timeout(PING_TIMEOUT + PING_INTERVAL, silent_port.read_to_end(&mut rest))
        .await
        .expect("the forward of a silent client was not ended");
    let after = started.elapsed();
    assert!(
        after >= PING_TIMEOUT - Duration::from_secs(1),
        "ended after {after:?}, before the timeout"
    );
    drop(silent);

    let (pings, mut alive) = pings.await.expect("the reader");
    assert!(pings >= 2, "{pings} pings in {:?}", PING_TIMEOUT + PING_INTERVAL);
    // The one that answered still moves bytes.
    alive.send(Message::Binary("after".into())).await.expect("send");
    let mut got = [0u8; 5];
    within("bytes after the timeout", alive_port.read_exact(&mut got))
        .await
        .expect("read");
    assert_eq!(&got, b"after");
}

// ------------------------------------------------------------- the limits

#[tokio::test(flavor = "multi_thread")]
async fn e48_one_forward_has_a_limit_of_connections_and_a_device_a_limit_of_forwards() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let mut open = Vec::new();
    for _ in 0..FORWARD_CONNECTIONS_MAX {
        open.push(fwd::dial(&host.to(target.port())).await.expect("a connection under the limit"));
    }
    assert!(matches!(fwd::dial(&host.to(target.port())).await, Err(ForwardError::Refused(429))));
    // One that ends makes room for one more.
    drop(open.pop());
    let mut again = None;
    for _ in 0..200 {
        match fwd::dial(&host.to(target.port())).await {
            Ok(socket) => {
                again = Some(socket);
                break;
            }
            Err(ForwardError::Refused(429)) => tokio::time::sleep(Duration::from_millis(50)).await,
            Err(other) => panic!("{other}"),
        }
    }
    open.push(again.expect("room after a connection ended"));

    // Other ports of the same device: `FORWARDS_MAX` forwards in all.
    for n in 1..FORWARDS_MAX as u16 {
        host.list_as(n, vec![target]);
        open.push(fwd::dial(&host.to(n)).await.expect("a forward under the limit"));
    }
    host.list_as(60_000, vec![target]);
    assert!(matches!(fwd::dial(&host.to(60_000)).await, Err(ForwardError::Refused(429))));
    // Another device has its own count.
    let other = new_id();
    let token = host.devices.issue(&other, "another device").expect("a token");
    let mut to = host.to(60_000);
    (to.device_id, to.token) = (other, token);
    fwd::dial(&to).await.expect("the forward of another device");
}

// ------------------------------------------------------------- the client

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_client_side_carries_a_tcp_connection_through_the_forward() {
    const SIZE: usize = 50 * 1024 * 1024;
    let host = TestHost::start().await;
    // The port answers each connection with what it gets, and after the
    // word "download" with 50 MB.
    let (port, target) = listener().await;
    tokio::spawn(async move {
        while let Ok((mut stream, _)) = port.accept().await {
            tokio::spawn(async move {
                let mut word = [0u8; 8];
                if stream.read_exact(&mut word).await.is_err() {
                    return;
                }
                if &word == b"download" {
                    let mut at = 0;
                    while at < SIZE {
                        let piece: Vec<u8> = (at..(at + 64 * 1024).min(SIZE)).map(pattern).collect();
                        if stream.write_all(&piece).await.is_err() {
                            return;
                        }
                        at += piece.len();
                    }
                } else {
                    let _ = stream.write_all(&word).await;
                    let (mut rx, mut tx) = stream.split();
                    let _ = tokio::io::copy(&mut rx, &mut tx).await;
                }
            });
        }
    });
    host.list(target);
    let (local, address) = listener().await;
    tokio::spawn(fwd::serve_client(local, host.to(target.port())));

    // A plain TCP client of the local port: it knows nothing of WebSockets.
    let mut plain = TcpStream::connect(address).await.expect("connect");
    plain.write_all(b"download").await.expect("write");
    let mut at = 0;
    let mut piece = vec![0u8; 256 * 1024];
    loop {
        let count = within("the download", plain.read(&mut piece)).await.expect("read");
        if count == 0 {
            break;
        }
        assert!(
            piece[..count].iter().enumerate().all(|(i, byte)| *byte == pattern(at + i)),
            "wrong bytes after {at}"
        );
        at += count;
    }
    assert_eq!(at, SIZE);

    // Two connections at the same time, each with its own bytes.
    let mut one = TcpStream::connect(address).await.expect("connect");
    let mut two = TcpStream::connect(address).await.expect("connect");
    one.write_all(b"the first connection").await.expect("write");
    two.write_all(b"the second connection").await.expect("write");
    let (mut a, mut b) = ([0u8; 20], [0u8; 21]);
    within("the echo", two.read_exact(&mut b)).await.expect("read");
    within("the echo", one.read_exact(&mut a)).await.expect("read");
    assert_eq!((&a[..], &b[..]), (&b"the first connection"[..], &b"the second connection"[..]));

    // A port that is not listed any more: the local connection is closed.
    host.ports.listed.lock().expect("lock").clear();
    let mut refused = TcpStream::connect(address).await.expect("connect");
    let mut rest = Vec::new();
    let _ = within("the end of a refused connection", refused.read_to_end(&mut rest)).await;
    assert!(rest.is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_client_side_closes_one_connection_more_than_the_limit_at_once() {
    let host = TestHost::start().await;
    let target = echo().await;
    host.list(target);
    let (local, address) = listener().await;
    tokio::spawn(fwd::serve_client(local, host.to(target.port())));
    let mut open = Vec::new();
    for n in 0..FORWARD_CONNECTIONS_MAX {
        let mut stream = TcpStream::connect(address).await.expect("connect");
        stream.write_all(&[n as u8]).await.expect("write");
        let mut back = [0u8; 1];
        within("the echo", stream.read_exact(&mut back)).await.expect("read");
        open.push(stream);
    }
    assert_eq!(host.asked(), FORWARD_CONNECTIONS_MAX);
    let mut more = TcpStream::connect(address).await.expect("connect");
    let mut rest = Vec::new();
    let _ = within("the end of one connection too many", more.read_to_end(&mut rest)).await;
    assert!(rest.is_empty());
    assert_eq!(
        host.asked(),
        FORWARD_CONNECTIONS_MAX,
        "the client asked the host for a connection over its limit"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_host_that_does_not_answer_the_upgrade_request_ends_the_dial() {
    // Something takes the connection and says nothing.
    let (silent, address) = listener().await;
    let held = tokio::spawn(async move {
        let mut held = Vec::new();
        while let Ok((stream, _)) = silent.accept().await {
            held.push(stream);
        }
    });
    let to = ForwardTo {
        host: address.to_string(),
        workspace_id: new_id(),
        port: 3000,
        device_id: new_id(),
        token: "0".repeat(64),
    };
    let started = Instant::now();
    let answer = within("the end of the dial", fwd::dial(&to)).await;
    assert!(matches!(answer, Err(ForwardError::Failed(_))), "the dial ended with a socket");
    assert!(started.elapsed() >= FORWARD_DIAL_TIMEOUT, "ended after {:?}", started.elapsed());
    held.abort();
}

// ------------------------------------------------- the checker of card E48

/// Checker of E48, finding 2. A reader that is alive but slow: a browser
/// that pauses a download, `curl --limit-rate`, a dev server at a
/// breakpoint. The side that is stuck in its write reads no message, so it
/// answers no ping and sees no pong: after `PING_TIMEOUT` both ends cut a
/// forward whose peer is there. The download must wait for its reader
/// ("a side that reads slowly slows the other side down"), and arrive whole.
#[tokio::test(flavor = "multi_thread")]
async fn e48_check_a_download_whose_reader_pauses_longer_than_the_ping_timeout_arrives_whole() {
    const SIZE: usize = 50 * 1024 * 1024;
    let host = TestHost::start().await;
    let (port, target) = listener().await;
    tokio::spawn(async move {
        let (mut stream, _) = port.accept().await.expect("accept");
        let mut at = 0;
        while at < SIZE {
            let piece: Vec<u8> = (at..(at + 64 * 1024).min(SIZE)).map(pattern).collect();
            if stream.write_all(&piece).await.is_err() {
                return;
            }
            at += piece.len();
        }
    });
    host.list(target);
    let (local, address) = listener().await;
    tokio::spawn(fwd::serve_client(local, host.to(target.port())));

    let mut plain = TcpStream::connect(address).await.expect("connect");
    // The reader takes the first megabyte, then nothing for a while.
    let mut at = 0;
    let mut piece = vec![0u8; 256 * 1024];
    while at < 1024 * 1024 {
        let count = within("the download", plain.read(&mut piece)).await.expect("read");
        assert!(count > 0, "the download ended after {at} bytes");
        at += count;
    }
    tokio::time::sleep(PING_TIMEOUT + Duration::from_secs(5)).await;
    loop {
        let count = match within("the download", plain.read(&mut piece)).await {
            Ok(0) | Err(_) => break,
            Ok(count) => count,
        };
        assert!(
            piece[..count].iter().enumerate().all(|(i, byte)| *byte == pattern(at + i)),
            "wrong bytes after {at}"
        );
        at += count;
    }
    assert_eq!(
        at,
        SIZE,
        "a download whose reader paused for {:?} was cut",
        PING_TIMEOUT + Duration::from_secs(5)
    );
}
