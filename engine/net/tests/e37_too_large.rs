//! Tests of card E37: a message of a `session:` stream, or the result of a
//! command, that does not fit in one message frame is never dropped in
//! silence (CONTRACTS-3.md sections 11.1 and 11.2). The chats here are a
//! stand-in above the registry.

use std::sync::Arc;
use std::time::Duration;

use bastion_core::limits::SESSION_SUBSCRIBER_QUEUE;
use bastion_core::{EngineError, Paths};
use bastion_net::client::{Client, Credentials, Incoming};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::DeviceStore;
use bastion_net::local::LocalListener;
use bastion_protocol::frame::MAX_MESSAGE_FRAME;
use bastion_protocol::ids::{StreamName, new_id};
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::{self, ErrorCode};
use bastion_term::registry::{Registry, RegistryOptions, SessionSubscription, Upper};
use tokio::sync::{broadcast, mpsc, watch};

const PATIENCE: Duration = Duration::from_secs(5);

/// An event that no message frame holds.
fn too_large(seq: u64) -> pb::AgentEvent {
    pb::AgentEvent {
        seq,
        raw_ref: Some(pb::RecordRef { segment: 1, offset: seq }),
        body: Some(pb::agent_event::Body::Notice(pb::Notice {
            level: pb::NoticeLevel::Info as i32,
            text: "x".repeat(MAX_MESSAGE_FRAME + 1),
            ..Default::default()
        })),
        ..Default::default()
    }
}

/// Two chats. The reset of `big_reset` is too large for a frame. `big_event`
/// has a small reset, and then whatever the test sends as a live event.
/// `read_events` answers with a list that is too large.
struct Large {
    big_reset: String,
    big_event: String,
    live: broadcast::Sender<pb::AgentEvent>,
}

impl Upper for Large {
    fn takes(&self, command: &pb::Command, _local: bool) -> bool {
        matches!(command.body, Some(pb::command::Body::ReadEvents(_)))
    }

    fn beside(&self, _command: &pb::Command) -> bool {
        false
    }

    fn execute(&self, command: pb::Command, _local: bool) -> std::pin::Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> {
        Box::pin(async move {
            let list = pb::EventList {
                first_seq: 1,
                events: vec![too_large(1)],
            };
            pb::CommandResult {
                command_id: command.command_id,
                result: Some(pb::command_result::Result::Events(list)),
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

    fn watch_session(
        &self,
        chat_id: String,
        _position: Option<pb::Position>,
        _lagged: bool,
    ) -> std::pin::Pin<Box<dyn Future<Output = Result<SessionSubscription, EngineError>> + Send>> {
        let mut state = pb::SessionReset {
            chat: Some(pb::Chat {
                chat_id: chat_id.clone(),
                ..Default::default()
            }),
            ..Default::default()
        };
        if chat_id == self.big_reset {
            state.pending_approvals = vec![too_large(1)];
        }
        let (_, replay) = mpsc::channel(1);
        let subscription = SessionSubscription {
            epoch: 65_536,
            reset: Some((pb::ResetReason::First, state)),
            replay,
            open: Vec::new(),
            events: self.live.subscribe(),
        };
        Box::pin(async move { Ok(subscription) })
    }
}

struct TestHost {
    _dir: tempfile::TempDir,
    chats: Arc<Large>,
    client: Client,
}

impl TestHost {
    async fn start() -> TestHost {
        let dir = tempfile::Builder::new().prefix("pw-e37-").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry");
        let chats = Arc::new(Large {
            big_reset: new_id(),
            big_event: new_id(),
            live: broadcast::channel(SESSION_SUBSCRIBER_QUEUE).0,
        });
        registry.set_upper(chats.clone());
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let device_id = new_id();
        let token = devices.issue(&device_id, "test device").expect("a token");
        // The sender lives as long as the listener: the engine never stops here.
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
        let client = Client::connect_local(&paths.socket(), &credentials).await.expect("connect");
        TestHost { _dir: dir, chats, client }
    }

    async fn next(&mut self, what: &str) -> FromHost {
        loop {
            let incoming = tokio::time::timeout(PATIENCE, self.client.next())
                .await
                .unwrap_or_else(|_| panic!("{what}: the host said nothing"))
                .expect("the connection")
                .expect("the connection is open");
            if let Incoming::Message(pb::HostMessage { body: Some(body) }) = incoming {
                return body;
            }
        }
    }

    /// The next message is the end of the stream of `handle`, with an error.
    async fn ended(&mut self, handle: u32, what: &str) {
        let FromHost::StreamError(error) = self.next(what).await else {
            panic!("{what}: not a stream error");
        };
        assert_eq!(
            (error.handle, error.ended, error.error.as_ref().map(|error| error.code)),
            (handle, true, Some(ErrorCode::Internal as i32)),
            "{what}"
        );
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_reset_that_fits_in_no_frame_ends_the_stream_with_an_error() {
    let mut host = TestHost::start().await;
    let stream = StreamName::Session(host.chats.big_reset.clone());
    host.client.subscribe(3, &stream, None).await.expect("subscribe");
    host.ended(3, "a reset that is too large").await;
    // The connection lives on.
    host.client.ping().await.expect("ping");
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_an_event_that_fits_in_no_frame_ends_the_stream_with_an_error() {
    let mut host = TestHost::start().await;
    let stream = StreamName::Session(host.chats.big_event.clone());
    host.client.subscribe(4, &stream, None).await.expect("subscribe");
    assert!(matches!(host.next("the reset").await, FromHost::ResumeReset(_)));
    host.chats.live.send(too_large(1)).expect("a subscriber");
    host.ended(4, "an event that is too large").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_command_result_that_fits_in_no_frame_is_answered_with_an_error() {
    let mut host = TestHost::start().await;
    let read = pb::command::Body::ReadEvents(pb::ReadEvents {
        chat_id: host.chats.big_event.clone(),
        before_seq: 2,
    });
    let result = tokio::time::timeout(PATIENCE, host.client.command(read))
        .await
        .expect("the command is answered")
        .expect("the connection");
    let Some(pb::command_result::Result::Error(error)) = result.result else {
        panic!("not an error: the result cannot have been sent");
    };
    assert_eq!(error.code, ErrorCode::Internal as i32);
}
