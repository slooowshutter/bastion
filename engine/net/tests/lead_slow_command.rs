//! Found by the lead with card E49: a command that takes longer than
//! `PING_TIMEOUT` (a clone, an archive, the wait of an import) lost its
//! client. `Client::command` sent nothing while it waited, and the host
//! closes a connection that is silent that long (CONTRACTS.md section 5).

use std::sync::Arc;
use std::time::Duration;

use bastion_core::limits::PING_TIMEOUT;
use bastion_core::{EngineError, Paths};
use bastion_net::client::{Client, Credentials};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::DeviceStore;
use bastion_net::local::LocalListener;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_term::registry::{Registry, RegistryOptions, Upper};
use tokio::sync::watch;

/// An upper engine whose `read_events` answers after `wait`.
struct Slow {
    wait: Duration,
}

impl Upper for Slow {
    fn takes(&self, command: &pb::Command, _local: bool) -> bool {
        matches!(command.body, Some(pb::command::Body::ReadEvents(_)))
    }

    fn beside(&self, _command: &pb::Command) -> bool {
        true
    }

    fn execute(&self, command: pb::Command, _local: bool) -> std::pin::Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
        let wait = self.wait;
        Box::pin(async move {
            tokio::time::sleep(wait).await;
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

#[tokio::test]
async fn lead_a_command_that_takes_longer_than_the_ping_timeout_gets_its_answer() {
    let dir = tempfile::Builder::new().prefix("pw-slow-").tempdir_in("/tmp").expect("temp dir");
    let paths = Paths::new(dir.path());
    let mut options = RegistryOptions::new(paths.clone());
    options.shell = vec!["/bin/sh".into()];
    let registry = Registry::load(options).await.expect("the registry");
    registry.set_upper(Arc::new(Slow {
        wait: PING_TIMEOUT + Duration::from_secs(3),
    }));
    let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
    let device_id = new_id();
    let token = devices.issue(&device_id, "test device").expect("a token");
    let (stopping, stopped) = watch::channel(false);
    let host = Host {
        name: "Test Host".into(),
        build: bastion_core::BUILD.into(),
        devices,
        registry,
        stopping: stopped,
    };
    let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
    tokio::spawn(async move {
        let _stopping = stopping;
        while let Ok((rx, tx)) = listener.accept().await {
            tokio::spawn(conn::serve(rx, tx, "local test client".into(), Via::Local, host.clone()));
        }
    });
    let credentials = Credentials {
        device_id,
        token,
        build: bastion_core::BUILD.into(),
    };
    let mut client = Client::connect_local(&paths.socket(), &credentials).await.expect("connect");

    let body = pb::command::Body::ReadEvents(pb::ReadEvents::default());
    let answered = tokio::time::timeout(PING_TIMEOUT * 2, client.command(body))
        .await
        .expect("an answer in time");
    let result = answered.expect("the connection stayed open while the command ran");
    assert!(matches!(result.result, Some(pb::command_result::Result::Done(_))), "{result:?}");
    // The pongs of the wait are not kept for the next reader.
    let nothing = tokio::time::timeout(Duration::from_millis(300), client.next()).await;
    assert!(nothing.is_err(), "{nothing:?}");
}

#[tokio::test]
async fn bug_a_command_in_flight_keeps_the_writer_open_at_the_end() {
    let dir = tempfile::Builder::new().prefix("pw-slow-").tempdir_in("/tmp").expect("temp dir");
    let paths = Paths::new(dir.path());
    let mut options = RegistryOptions::new(paths.clone());
    options.shell = vec!["/bin/sh".into()];
    let registry = Registry::load(options).await.expect("the registry");
    registry.set_upper(Arc::new(Slow {
        wait: Duration::from_secs(30),
    }));
    let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
    let device_id = new_id();
    let token = devices.issue(&device_id, "test device").expect("a token");
    let (_stopping, stopped) = watch::channel(false);
    let host = Host {
        name: "Test Host".into(),
        build: bastion_core::BUILD.into(),
        devices,
        registry,
        stopping: stopped,
    };
    let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
    let credentials = Credentials {
        device_id,
        token,
        build: bastion_core::BUILD.into(),
    };
    let served = tokio::spawn(async move {
        let (rx, tx) = listener.accept().await.expect("accept");
        conn::serve(rx, tx, "local test client".into(), Via::Local, host).await;
    });
    let mut client = Client::connect_local(&paths.socket(), &credentials).await.expect("connect");
    let body = pb::command::Body::ReadEvents(pb::ReadEvents::default());
    let _ = tokio::time::timeout(Duration::from_millis(300), client.command(body)).await;
    drop(client);
    // The writer ends when the queue closes, not after the last words wait.
    let ended = tokio::time::timeout(Duration::from_millis(1000), served).await;
    assert!(ended.is_ok(), "the connection stayed open for the command in flight");
}
