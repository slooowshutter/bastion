//! Card E3008: the local socket knows the process at the other end of each
//! connection (CONTRACTS-30.md 4.3). `accept` reads it before any frame,
//! the `Caller` of the connection carries it, a connection of the tailnet
//! has none, and a connection of the local socket whose process is not
//! known is not served.

use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_core::{BUILD, EngineError, Paths};
use bastion_net::carrier::{CarrierRx, CarrierTx};
use bastion_net::client::{Client, Credentials};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::DeviceStore;
use bastion_net::local::{self, LocalListener};
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::ids::new_id;
use bastion_protocol::message::encode_client;
use bastion_protocol::pb;
use bastion_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};
use bastion_term::procinfo;
use bastion_term::registry::{Caller, Registry, RegistryOptions, Upper};
use tokio::sync::watch;

const PATIENCE: Duration = Duration::from_secs(30);

fn short_dir() -> tempfile::TempDir {
    tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir in /tmp")
}

/// The process at the other end of a connection that this process makes
/// is this process.
#[tokio::test]
async fn e3008_the_peer_of_a_connection_of_this_process_is_this_process() {
    let dir = short_dir();
    let path = dir.path().join("s");
    let listener = LocalListener::bind(&path).expect("bind");
    let (accepted, connected) = tokio::join!(listener.accept(), local::connect(&path));
    let (server_rx, _server_tx) = accepted.expect("accept");
    let (client_rx, _client_tx) = connected.expect("connect");
    assert_eq!(server_rx.peer_pid(), Some(std::process::id()));
    // The side that connected does not read it.
    assert_eq!(client_rx.peer_pid(), None);
}

/// The process at the other end of a connection of a child is the child,
/// and its parent is this process.
#[tokio::test]
async fn e3008_the_peer_of_a_connection_of_a_child_is_the_child() {
    let dir = short_dir();
    let path = dir.path().join("s");
    let listener = LocalListener::bind(&path).expect("bind");
    let connect = "import socket, sys, time\ns = socket.socket(socket.AF_UNIX)\ns.connect(sys.argv[1])\ntime.sleep(30)\n";
    let mut child = tokio::process::Command::new("python3")
        .arg("-c")
        .arg(connect)
        .arg(&path)
        .kill_on_drop(true)
        .spawn()
        .expect("python3");
    let accepted = tokio::time::timeout(PATIENCE, listener.accept()).await;
    let (rx, _tx) = accepted.expect("the child connected in time").expect("accept");
    let child_pid = child.id().expect("the pid of the child");
    let parent = tokio::task::spawn_blocking(move || procinfo::parent_pid(child_pid))
        .await
        .expect("the blocking task");
    let _ = child.kill().await;
    assert_eq!(rx.peer_pid(), Some(child_pid));
    assert_eq!(parent.expect("the parent of the child"), std::process::id());
}

/// An upper engine that keeps the `Caller` of each command.
#[derive(Default, Clone)]
struct Seen(Arc<Mutex<Vec<Caller>>>);

impl Seen {
    fn callers(&self) -> Vec<Caller> {
        self.0.lock().expect("lock").clone()
    }
}

impl Upper for Seen {
    fn takes(&self, command: &pb::Command, _local: bool) -> bool {
        matches!(command.body, Some(pb::command::Body::ReadEvents(_)))
    }

    fn beside(&self, _command: &pb::Command) -> bool {
        false
    }

    /// Not called: the connection calls `execute_from`. A command with no
    /// caller is kept as the default `Caller`.
    fn execute(&self, command: pb::Command, local: bool) -> std::pin::Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
        let caller = Caller {
            local,
            ..Default::default()
        };
        self.execute_from(command, &caller)
    }

    fn execute_from(&self, command: pb::Command, caller: &Caller) -> std::pin::Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
        self.0.lock().expect("lock").push(caller.clone());
        Box::pin(async move {
            pb::CommandResult {
                command_id: command.command_id,
                result: Some(pb::command_result::Result::Done(pb::Done {})),
            }
        })
    }

    fn refresh(&self) -> std::pin::Pin<Box<dyn Future<Output = ()> + Send>> {
        Box::pin(async {})
    }

    fn watch_git(
        &self,
        _workspace_id: String,
    ) -> std::pin::Pin<Box<dyn Future<Output = Result<watch::Receiver<pb::GitState>, EngineError>> + Send>> {
        Box::pin(async { Err(EngineError::not_found("no git here")) })
    }
}

/// Every peer of the WebSocket is the owner.
struct Owner;

impl PeerIdentity for Owner {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }
}

/// A host with the upper engine `Seen` and a device that may connect.
struct World {
    _dir: tempfile::TempDir,
    paths: Paths,
    host: Host,
    seen: Seen,
    credentials: Credentials,
    _stopping: watch::Sender<bool>,
}

impl World {
    async fn new() -> World {
        let dir = short_dir();
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry");
        let seen = Seen::default();
        registry.set_upper(Arc::new(seen.clone()));
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: BUILD.into(),
            devices,
            registry,
            stopping: stopped,
        };
        World {
            _dir: dir,
            paths,
            host,
            seen,
            credentials: Credentials {
                device_id,
                token,
                build: BUILD.into(),
            },
            _stopping: stopping,
        }
    }

    fn listen_local(&self) {
        let listener = LocalListener::bind(&self.paths.socket()).expect("the local socket");
        let host = self.host.clone();
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local test client".into(), Via::Local, host.clone()));
            }
        });
    }

    async fn command(&self, client: &mut Client) {
        let body = pb::command::Body::ReadEvents(pb::ReadEvents::default());
        let result = tokio::time::timeout(PATIENCE, client.command(body))
            .await
            .expect("in time")
            .expect("a result");
        assert!(matches!(result.result, Some(pb::command_result::Result::Done(_))), "{result:?}");
    }
}

/// The `Caller` of a connection of the local socket carries the pid of
/// the process at its other end; one of the tailnet carries none.
#[tokio::test]
async fn e3008_the_caller_of_the_local_socket_has_the_pid_of_its_peer() {
    let w = World::new().await;
    w.listen_local();
    let mut local = Client::connect_local(&w.paths.socket(), &w.credentials).await.expect("connect");
    w.command(&mut local).await;

    let ws = ws::listen_on_loopback_for_tests(Owner, w.host.clone())
        .await
        .expect("the WebSocket");
    let url = format!("ws://{ws}{}", ws::SOCKET_PATH);
    let mut web = Client::connect_ws(&url, &w.credentials).await.expect("connect");
    w.command(&mut web).await;

    let callers = w.seen.callers();
    assert_eq!(callers.len(), 2, "{callers:?}");
    assert_eq!(
        (callers[0].local, callers[0].peer_pid.map(|peer| peer.pid)),
        (true, Some(std::process::id()))
    );
    assert_eq!((callers[1].local, callers[1].peer_pid.map(|peer| peer.pid)), (false, None));
}

/// A carrier of the local socket that does not know its peer (here: a
/// half of a socket pair, which no `accept` took) is not served: its
/// `Caller` would look like one that the engine makes itself.
#[tokio::test]
async fn e3008_a_local_connection_whose_process_is_not_known_is_not_served() {
    let w = World::new().await;
    let (ours, theirs) = tokio::net::UnixStream::pair().expect("a socket pair");
    let (rx, tx) = local::split(theirs);
    assert_eq!(rx.peer_pid(), None);
    let served = tokio::spawn(conn::serve(rx, tx, "a peer with no pid".into(), Via::Local, w.host.clone()));
    let (mut our_rx, mut our_tx) = local::split(ours);
    let hello = pb::ClientMessage {
        body: Some(pb::client_message::Body::Hello(pb::Hello {
            device_id: w.credentials.device_id.clone(),
            token: w.credentials.token.clone(),
            build: BUILD.into(),
            protocol: PROTOCOL_VERSION,
            protocol_min: PROTOCOL_VERSION_MIN,
            ..Default::default()
        })),
    };
    our_tx
        .send(encode_client(&hello).expect("a frame").into())
        .await
        .expect("send the hello");
    let answer = tokio::time::timeout(PATIENCE, our_rx.recv()).await.expect("an end in time");
    assert!(matches!(answer, Ok(None)), "closed with no welcome: {answer:?}");
    tokio::time::timeout(PATIENCE, served)
        .await
        .expect("served ends")
        .expect("the task");
    assert!(w.seen.callers().is_empty());
}
