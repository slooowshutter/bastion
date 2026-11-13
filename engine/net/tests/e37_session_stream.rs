//! Tests of card E37: how a connection serves a `session:<chat_id>` stream
//! (CONTRACTS-3.md section 11.2). The chats here are a stand-in above the
//! registry: these tests are about the order of the messages on the wire.
//! `engine/work/tests/e37_chats.rs` has the rules of the real chats.

use std::sync::{Arc, Mutex};
use std::time::Duration;

use pitwall_core::limits::SESSION_SUBSCRIBER_QUEUE;
use pitwall_core::{EngineError, Paths};
use pitwall_net::client::{Client, Credentials, Incoming};
use pitwall_net::conn::{self, Host, Via};
use pitwall_net::devices::DeviceStore;
use pitwall_net::local::LocalListener;
use pitwall_protocol::ids::{StreamName, new_id};
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::{self, ErrorCode, ResetReason};
use pitwall_term::registry::{Registry, RegistryOptions, SessionSubscription, Upper};
use tokio::sync::{broadcast, mpsc, watch};

const PATIENCE: Duration = Duration::from_secs(40);
const EPOCH: u32 = 65_536;

fn event(seq: u64, text: &str) -> pb::AgentEvent {
    pb::AgentEvent {
        seq,
        raw_ref: (seq > 0).then_some(pb::RecordRef { segment: 1, offset: seq }),
        body: Some(pb::agent_event::Body::Notice(pb::Notice {
            level: pb::NoticeLevel::Info as i32,
            text: text.to_string(),
            ..Default::default()
        })),
        ..Default::default()
    }
}

/// One chat with three stored events and one item that streams.
struct OneChat {
    chat_id: String,
    live: broadcast::Sender<pb::AgentEvent>,
    /// Each subscribe: its position, and if the subscriber lost its place.
    asked: Mutex<Vec<(Option<u64>, bool)>>,
}

impl Upper for OneChat {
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

    fn watch_session(
        &self,
        chat_id: String,
        position: Option<pb::Position>,
        lagged: bool,
    ) -> std::pin::Pin<Box<dyn Future<Output = Result<SessionSubscription, EngineError>> + Send>> {
        if chat_id != self.chat_id {
            return Box::pin(async move { Err(EngineError::not_found(format!("no chat {chat_id}"))) });
        }
        self.asked
            .lock()
            .expect("lock")
            .push((position.as_ref().map(|position| position.at), lagged));
        let stored: Vec<pb::AgentEvent> = (1..=3).map(|seq| event(seq, "stored")).collect();
        let reset = |reason, seq| {
            let state = pb::SessionReset {
                seq,
                chat: Some(pb::Chat {
                    chat_id: chat_id.clone(),
                    last_seq: 3,
                    ..Default::default()
                }),
                ..Default::default()
            };
            Some((reason, state))
        };
        // A subscriber that lost its place gets a reset at the end, so the
        // test sees what comes after it.
        let (reset, from) = match position {
            _ if lagged => (reset(ResetReason::TooFarBehind, 3), 3),
            None => (reset(ResetReason::First, 0), 0),
            Some(position) => (None, position.at as usize),
        };
        let (replayed, replay) = mpsc::channel(8);
        tokio::spawn(async move {
            for stored in stored.into_iter().skip(from) {
                let _ = replayed.send(Ok(stored)).await;
            }
        });
        let subscription = SessionSubscription {
            epoch: EPOCH,
            reset,
            replay,
            open: vec![event(0, "streams")],
            events: self.live.subscribe(),
        };
        Box::pin(async move { Ok(subscription) })
    }
}

struct TestHost {
    _dir: tempfile::TempDir,
    chat: Arc<OneChat>,
    client: Client,
}

impl TestHost {
    async fn start() -> TestHost {
        let dir = tempfile::Builder::new().prefix("pw-e37-").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(dir.path());
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        let registry = Registry::load(options).await.expect("the registry");
        let chat = Arc::new(OneChat {
            chat_id: new_id(),
            live: broadcast::channel(SESSION_SUBSCRIBER_QUEUE).0,
            asked: Mutex::new(Vec::new()),
        });
        registry.set_upper(chat.clone());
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
        TestHost { _dir: dir, chat, client }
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

    /// The next event of the stream: its handle, its number and its text.
    async fn next_event(&mut self) -> (u32, u64, String) {
        match self.next().await {
            FromHost::SessionEvent(pb::SessionEvent {
                handle,
                event: Some(event),
            }) => {
                let text = match event.body {
                    Some(pb::agent_event::Body::Notice(notice)) => notice.text,
                    other => panic!("not the event of this test: {other:?}"),
                };
                (handle, event.seq, text)
            }
            other => panic!("not a session event: {other:?}"),
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_session_stream_is_a_reset_the_stored_events_the_open_items_and_then_live() {
    let mut host = TestHost::start().await;
    let stream = StreamName::Session(host.chat.chat_id.clone());
    host.client.subscribe(7, &stream, None).await.expect("subscribe");
    let FromHost::ResumeReset(reset) = host.next().await else {
        panic!("not a reset");
    };
    assert_eq!((reset.handle, reset.epoch, reset.reason), (7, EPOCH, ResetReason::First as i32));
    let Some(pb::resume_reset::State::Session(state)) = reset.state else {
        panic!("not a session reset");
    };
    assert_eq!((state.seq, state.chat.map(|chat| chat.last_seq)), (0, Some(3)));
    for seq in 1..=3 {
        assert_eq!(host.next_event().await, (7, seq, "stored".to_string()));
    }
    assert_eq!(
        host.next_event().await,
        (7, 0, "streams".to_string()),
        "the item that streams, after the stored events"
    );
    host.chat.live.send(event(4, "live")).expect("a subscriber");
    host.chat.live.send(event(0, "a piece")).expect("a subscriber");
    assert_eq!(host.next_event().await, (7, 4, "live".to_string()));
    assert_eq!(host.next_event().await, (7, 0, "a piece".to_string()));

    // With a position: `resume_current`, then what the client misses.
    let position = pb::Position { epoch: EPOCH, at: 2 };
    host.client.subscribe(8, &stream, Some(position)).await.expect("subscribe");
    assert_eq!(host.next().await, FromHost::ResumeCurrent(pb::ResumeCurrent { handle: 8 }));
    assert_eq!(host.next_event().await, (8, 3, "stored".to_string()));
    assert_eq!(host.next_event().await, (8, 0, "streams".to_string()));
    assert_eq!(*host.chat.asked.lock().expect("lock"), [(None, false), (Some(2), false)]);

    // An unsubscribe ends the stream of that handle only.
    host.client.unsubscribe(7).await.expect("unsubscribe");
    host.client.ping().await.expect("ping");
    host.chat.live.send(event(5, "after")).expect("a subscriber");
    assert_eq!(host.next_event().await, (8, 5, "after".to_string()));

    // No such chat, and a name that is no stream.
    host.client
        .subscribe(9, &StreamName::Session(new_id()), None)
        .await
        .expect("subscribe");
    let FromHost::StreamError(error) = host.next().await else {
        panic!("not a stream error");
    };
    assert_eq!(
        (error.handle, error.ended, error.error.map(|error| error.code)),
        (9, true, Some(ErrorCode::NotFound as i32))
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e37_a_client_that_does_not_read_gets_a_new_reset_and_nothing_is_dropped_in_silence() {
    let mut host = TestHost::start().await;
    let stream = StreamName::Session(host.chat.chat_id.clone());
    host.client.subscribe(1, &stream, None).await.expect("subscribe");
    assert!(matches!(host.next().await, FromHost::ResumeReset(_)));
    for _ in 0..4 {
        host.next_event().await;
    }
    // The client stops reading. Large events fill its connection, and more
    // events come than the queue of a subscriber holds.
    let large = "x".repeat(200_000);
    for seq in 0..200 {
        host.chat.live.send(event(4 + seq, &large)).expect("a subscriber");
    }
    tokio::time::sleep(Duration::from_millis(300)).await;
    for seq in 0..SESSION_SUBSCRIBER_QUEUE as u64 + 100 {
        host.chat.live.send(event(204 + seq, "small")).expect("a subscriber");
    }
    // It reads again: the events that were on their way, with no gap, then
    // a reset. The engine says so: it does not go on as if nothing was lost.
    let mut expected = 4;
    let reset = loop {
        match host.next().await {
            FromHost::SessionEvent(pb::SessionEvent { event: Some(event), .. }) => {
                assert_eq!(event.seq, expected, "no gap before the reset");
                expected += 1;
            }
            FromHost::ResumeReset(reset) => break reset,
            other => panic!("not of this stream: {other:?}"),
        }
    };
    assert!(expected < 204 + SESSION_SUBSCRIBER_QUEUE as u64, "events were lost: {expected}");
    assert_eq!((reset.handle, reset.reason), (1, ResetReason::TooFarBehind as i32));
    assert_eq!(*host.chat.asked.lock().expect("lock"), [(None, false), (None, true)]);
    // The stream goes on after the reset.
    assert_eq!(host.next_event().await, (1, 0, "streams".to_string()));
    host.chat.live.send(event(9_000, "after")).expect("a subscriber");
    assert_eq!(host.next_event().await, (1, 9_000, "after".to_string()));
}
