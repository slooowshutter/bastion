//! Card E415a: how a connection serves the `device` stream (CONTRACTS-4.md
//! section 2, 14.3 rule 5). The device tool here is a stand-in above the
//! registry: this test is about what goes on the wire when the upper engine
//! ends the events of a subscription. `engine/work/tests/e415a_*` and
//! `e415b_*` have the rules of the real device tool.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use pitwall_core::{EngineError, Paths};
use pitwall_net::client::{Client, Credentials, Incoming};
use pitwall_net::conn::{self, Host, Via};
use pitwall_net::devices::DeviceStore;
use pitwall_net::local::LocalListener;
use pitwall_protocol::ids::{StreamName, new_id};
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{self, ErrorCode};
use pitwall_term::registry::{Caller, DeviceSubscription, Registry, RegistryOptions, Upper};
use tokio::sync::{mpsc, watch};

const PATIENCE: Duration = Duration::from_secs(40);

fn request(request_id: &str) -> pb::DeviceRunRequest {
    pb::DeviceRunRequest {
        request_id: request_id.to_string(),
        command: "hostname".to_string(),
        timeout_s: 5,
        ..Default::default()
    }
}

/// One device. Each subscribe gets a reset with one request, `r<n>` for the
/// n-th subscribe, and a queue whose sender the test holds.
#[derive(Default)]
struct OneDevice {
    senders: Mutex<Vec<Option<mpsc::Sender<pb::device_event::Event>>>>,
    /// The device turned the tool off: a subscribe is refused, as the
    /// engine refuses a device with no row.
    off: AtomicBool,
}

impl OneDevice {
    /// Ends the events of the n-th subscription, as the engine does.
    fn end(&self, n: usize) {
        self.senders.lock().expect("lock")[n] = None;
    }

    async fn send(&self, n: usize, event: pb::device_event::Event) {
        let sender = self.senders.lock().expect("lock")[n].clone().expect("a live subscription");
        sender.send(event).await.expect("the stream reads");
    }
}

impl Upper for OneDevice {
    fn takes(&self, _command: &pb::Command, _local: bool) -> bool {
        false
    }

    fn beside(&self, _command: &pb::Command) -> bool {
        false
    }

    fn execute(&self, command: pb::Command, _local: bool) -> std::pin::Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
        Box::pin(async move {
            pb::CommandResult {
                command_id: command.command_id,
                result: None,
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

    fn watch_device(&self, _caller: &Caller) -> std::pin::Pin<Box<dyn Future<Output = Result<DeviceSubscription, EngineError>> + Send>> {
        if self.off.load(Ordering::SeqCst) {
            return Box::pin(async {
                Err(EngineError::new(
                    ErrorCode::FailedPrecondition,
                    "this device did not turn the device tool on",
                ))
            });
        }
        let (sender, events) = mpsc::channel(8);
        let mut senders = self.senders.lock().expect("lock");
        let reset = pb::DeviceReset {
            pending: vec![request(&format!("r{}", senders.len()))],
        };
        senders.push(Some(sender));
        Box::pin(async move { Ok(DeviceSubscription { reset, events }) })
    }
}

struct TestHost {
    _dir: tempfile::TempDir,
    device: Arc<OneDevice>,
    client: Client,
}

impl TestHost {
    async fn start() -> TestHost {
        let dir = tempfile::Builder::new().prefix("pw-e415a-").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry");
        let device = Arc::new(OneDevice::default());
        registry.set_upper(device.clone());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        // The sender lives as long as the listener: the engine never stops here.
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: pitwall_core::BUILD.into(),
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
            build: pitwall_core::BUILD.into(),
        };
        let client = Client::connect_local(&paths.socket(), &credentials).await.expect("connect");
        TestHost { _dir: dir, device, client }
    }

    async fn next(&mut self) -> FromHost {
        loop {
            let incoming = tokio::time::timeout(PATIENCE, self.client.next())
                .await
                .expect("a message in time")
                .expect("the connection")
                .expect("the connection is open");
            if let Incoming::Message(pb::HostMessage { body: Some(body) }) = incoming {
                return body;
            }
        }
    }

    /// The next reset of the stream: its handle and the IDs of its requests.
    async fn next_reset(&mut self) -> (u32, Vec<String>) {
        match self.next().await {
            FromHost::ResumeReset(pb::ResumeReset {
                handle,
                reason,
                state: Some(pb::resume_reset::State::Device(reset)),
                ..
            }) => {
                assert_eq!(reason, pb::ResetReason::SnapshotOnly as i32);
                (handle, reset.pending.into_iter().map(|r| r.request_id).collect())
            }
            other => panic!("not a device reset: {other:?}"),
        }
    }
}

/// Code check 3, finding 6: when the engine ends the events of a slow
/// subscription (its queue was full), the stream asks again and the device
/// gets a new reset with the requests that wait, on the same handle; the
/// tool stays on. Only when the device has the tool no more does the stream
/// end, with "The device tool is off for this device.". The old stream
/// ended at once with that text, and the app, which does not subscribe
/// again, showed the tool off until its next connection.
#[tokio::test(flavor = "multi_thread")]
async fn e415a_a_slow_device_stream_gets_a_new_reset() {
    let mut host = TestHost::start().await;
    host.client.subscribe(5, &StreamName::Device, None).await.expect("subscribe");
    assert_eq!(host.next_reset().await, (5, vec!["r0".to_string()]));
    host.device.send(0, pb::device_event::Event::Cancelled("r0".into())).await;
    assert!(matches!(
        host.next().await,
        FromHost::DeviceEvent(pb::DeviceEvent { handle: 5, event: Some(pb::device_event::Event::Cancelled(id)) }) if id == "r0"
    ));

    // The engine ends the events of the subscription: a new reset, the same handle.
    host.device.end(0);
    assert_eq!(host.next_reset().await, (5, vec!["r1".to_string()]));
    host.device.send(1, pb::device_event::Event::Request(request("r2"))).await;
    assert!(matches!(
        host.next().await,
        FromHost::DeviceEvent(pb::DeviceEvent { handle: 5, event: Some(pb::device_event::Event::Request(r)) }) if r.request_id == "r2"
    ));

    // The device turned the tool off: the stream ends with the text of section 2.
    host.device.off.store(true, Ordering::SeqCst);
    host.device.end(1);
    match host.next().await {
        FromHost::StreamError(pb::StreamError {
            handle: 5,
            ended: true,
            error: Some(error),
        }) => {
            assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
            assert_eq!(error.message, "The device tool is off for this device.");
        }
        other => panic!("not the end of the stream: {other:?}"),
    }
}
