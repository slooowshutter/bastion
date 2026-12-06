//! Acceptance tests of card E707b: the push rows, `register_push`,
//! `remove_push`, `set_presence`, the choice of the devices that get a push,
//! and its payload (CONTRACTS-7.md 7.3, 7.4, 12.2, 12.3). The sender is a
//! fake that records each push; time is an `Instant` that the test moves.

use std::future::Future;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bastion_core::limits::{APNS_PAYLOAD_MAX_BYTES, NOTIFY_MIN_GAP, PUSH_BODY_MAX, PUSH_TITLE_MAX, PUSH_TOKEN_MAX_CHARS, PUSH_TOPIC_MAX};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore, PairedDevice};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_store::{PushTargetRow, SharedStore, Store, StoreError};
use bastion_term::registry::Caller;
use bastion_work::push::{Notification, NotifyKind};
use bastion_work::push_rows::{
    NOT_A_PHONE, Push, PushAnswer, PushError, PushSender, PushState, connection_closed, deliver, forget_push_of_revoked, payload,
    register_push, remove_push, set_presence,
};

const HOST: &str = "11111111-2222-4333-8444-555555555555";
const TOPIC: &str = "com.marclamy.bastion";

/// A sender that records each push and answers what the test set for its
/// token (`Sent` by default).
#[derive(Default)]
struct Fake {
    sent: Mutex<Vec<Push>>,
    answers: Mutex<Vec<(String, Result<PushAnswer, PushError>)>>,
}

impl Fake {
    fn answer(&self, token: &str, answer: Result<PushAnswer, PushError>) {
        self.answers.lock().expect("lock").push((token.to_string(), answer));
    }

    /// The devices that got a push since the last call, in their order.
    fn take(&self) -> Vec<String> {
        self.sent.lock().expect("lock").drain(..).map(|push| push.device_id).collect()
    }

    fn pushes(&self) -> Vec<Push> {
        self.sent.lock().expect("lock").drain(..).collect()
    }
}

impl PushSender for Fake {
    fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send {
        let answer = self
            .answers
            .lock()
            .expect("lock")
            .iter()
            .find(|(token, _)| *token == push.token)
            .map(|(_, answer)| answer.clone())
            .unwrap_or(Ok(PushAnswer::Sent));
        self.sent.lock().expect("lock").push(push);
        async move { answer }
    }
}

/// A store, a devices file, and the push state of one engine.
struct World {
    dir: tempfile::TempDir,
    store: SharedStore,
    devices: DeviceStore,
    state: PushState,
}

impl World {
    fn new() -> World {
        let dir = tempfile::tempdir().expect("temp dir");
        let devices = DeviceStore::open(&dir.path().join("state/devices.json")).expect("the devices");
        World {
            dir,
            store: Arc::new(Mutex::new(Store::open_in_memory(1).expect("the store"))),
            devices,
            state: PushState::default(),
        }
    }

    /// A keyed phone of `devices.json` (CONTRACTS-7.md 12.1).
    fn phone(&self) -> String {
        let device_id = new_id();
        self.devices
            .store_paired(&PairedDevice {
                device_id: device_id.clone(),
                name: "Marc\u{2019}s iPhone".into(),
                kind: pb::DeviceKind::Phone,
                public_key: [vec![4u8], vec![7u8; 64]].concat(),
                paired_ms: 1_794_400_000_000,
                approved_by: CLI_DEVICE_ID.into(),
            })
            .expect("a keyed device");
        device_id
    }

    /// A token device (a Mac).
    fn mac(&self) -> String {
        let device_id = new_id();
        self.devices.issue(&device_id, "MacBook").expect("a token device");
        device_id
    }

    /// A phone with a push row of the token `token`.
    fn registered(&self, token: &str) -> String {
        let device_id = self.phone();
        register_push(&self.store, &self.devices, &ws(&device_id, 0), &register(token), 5).expect("registered");
        device_id
    }

    fn rows(&self) -> Vec<PushTargetRow> {
        self.store.lock().expect("lock").push_targets().expect("the rows")
    }

    fn row_ids(&self) -> Vec<String> {
        let mut ids: Vec<String> = self.rows().into_iter().map(|row| row.device_id).collect();
        ids.sort();
        ids
    }

    async fn deliver(&self, fake: &Fake, notification: &Notification, now: Instant) -> Vec<String> {
        deliver(fake, &self.state, &self.store, &self.devices, HOST, notification, now).await;
        let mut got = fake.take();
        got.sort();
        got
    }
}

fn ws(device_id: &str, connection: u64) -> Caller {
    Caller {
        device_id: device_id.into(),
        local: false,
        connection,
        peer_pid: None,
    }
}

fn register(token: &str) -> pb::RegisterPush {
    pb::RegisterPush {
        token: token.into(),
        environment: pb::PushEnvironment::Production as i32,
        topic: TOPIC.into(),
    }
}

fn presence(active: bool, chat_id: &str) -> pb::SetPresence {
    pb::SetPresence {
        active,
        chat_id: chat_id.into(),
    }
}

fn token(n: u8) -> String {
    format!("{:02x}", n).repeat(32)
}

fn note(chat_id: &str, kind: NotifyKind) -> Notification {
    Notification {
        chat_id: chat_id.into(),
        workspace_name: "caracas".into(),
        kind,
        tool_name: if kind == NotifyKind::NeedsYou {
            "Bash".into()
        } else {
            String::new()
        },
        deny_request_id: String::new(),
    }
}

fn sorted(mut ids: Vec<String>) -> Vec<String> {
    ids.sort();
    ids
}

fn assert_error(result: Result<(), bastion_core::EngineError>, code: ErrorCode, what: &str) -> String {
    match result {
        Err(error) => {
            assert_eq!(error.code, code, "{what}: {}", error.message);
            error.message
        }
        Ok(()) => panic!("{what}: accepted"),
    }
}

/// 12.2: one row for each device, replaced, removed, read in the order of
/// the device ID; a gone token removes only the row that still holds it.
#[test]
fn e707b_store_rows() {
    let store = Store::open_in_memory(1).expect("the store");
    let row = |device: &str, token: &str, environment| PushTargetRow {
        device_id: device.into(),
        token: token.into(),
        environment,
        topic: TOPIC.into(),
        updated_ms: 7,
    };
    store.put_push_target(&row("b", "bb", pb::PushEnvironment::Sandbox)).expect("put");
    store
        .put_push_target(&row("a", "aa", pb::PushEnvironment::Production))
        .expect("put");
    store
        .put_push_target(&row("b", "b2", pb::PushEnvironment::Production))
        .expect("replace");
    assert_eq!(
        store.push_targets().expect("rows"),
        vec![
            row("a", "aa", pb::PushEnvironment::Production),
            row("b", "b2", pb::PushEnvironment::Production)
        ]
    );
    assert!(matches!(
        store.put_push_target(&row("c", "cc", pb::PushEnvironment::Unspecified)),
        Err(StoreError::Invalid(_))
    ));
    assert!(
        !store.remove_push_token("b", "bb").expect("remove"),
        "an older token removes nothing"
    );
    assert_eq!(store.push_targets().expect("rows").len(), 2);
    assert!(store.remove_push_token("b", "b2").expect("remove"));
    store.remove_push_target("a").expect("remove");
    store.remove_push_target("a").expect("remove again");
    assert!(store.push_targets().expect("rows").is_empty());
}

/// 7.3: `register_push` and `remove_push` only from a keyed device on the
/// WebSocket; else `FAILED_PRECONDITION` "Push is for a paired phone.".
#[test]
fn e707b_register_needs_keyed_device() {
    let world = World::new();
    let phone = world.phone();
    let mac = world.mac();
    let revoked = world.phone();
    world.devices.revoke(&revoked).expect("revoke");
    let unknown = new_id();
    let local = Caller {
        device_id: CLI_DEVICE_ID.into(),
        local: true,
        connection: 1,
        peer_pid: None,
    };
    let local_phone = Caller {
        device_id: phone.clone(),
        local: true,
        connection: 2,
        peer_pid: None,
    };
    for (who, caller) in [
        ("the tool", &local),
        ("a phone ID on the local socket", &local_phone),
        ("a token device", &ws(&mac, 3)),
        ("a revoked phone", &ws(&revoked, 4)),
        ("an unknown device", &ws(&unknown, 5)),
    ] {
        let message = assert_error(
            register_push(&world.store, &world.devices, caller, &register(&token(1)), 9),
            ErrorCode::FailedPrecondition,
            who,
        );
        assert_eq!(message, NOT_A_PHONE, "{who}");
        assert_eq!(NOT_A_PHONE, "Push is for a paired phone.");
        let message = assert_error(
            remove_push(&world.store, &world.devices, caller),
            ErrorCode::FailedPrecondition,
            who,
        );
        assert_eq!(message, NOT_A_PHONE, "{who}");
    }
    assert!(world.rows().is_empty());

    register_push(&world.store, &world.devices, &ws(&phone, 6), &register(&token(1)), 9).expect("a phone registers");
    register_push(&world.store, &world.devices, &ws(&phone, 6), &register(&token(2)), 10).expect("again, in place");
    assert_eq!(
        world.rows(),
        vec![PushTargetRow {
            device_id: phone.clone(),
            token: token(2),
            environment: pb::PushEnvironment::Production,
            topic: TOPIC.into(),
            updated_ms: 10,
        }]
    );
    remove_push(&world.store, &world.devices, &ws(&phone, 6)).expect("removed");
    remove_push(&world.store, &world.devices, &ws(&phone, 6)).expect("removed again: safe to repeat");
    assert!(world.rows().is_empty());
}

/// 7.3: the token, the environment and the topic, each at its limits.
#[test]
fn e707b_register_checks_fields() {
    let world = World::new();
    let phone = world.phone();
    let caller = ws(&phone, 1);
    let try_register = |token: &str, environment: pb::PushEnvironment, topic: &str| {
        register_push(
            &world.store,
            &world.devices,
            &caller,
            &pb::RegisterPush {
                token: token.into(),
                environment: environment as i32,
                topic: topic.into(),
            },
            1,
        )
    };
    use pb::PushEnvironment::{Production, Sandbox, Unspecified};
    let longest = "a".repeat(PUSH_TOKEN_MAX_CHARS);
    assert_eq!(PUSH_TOKEN_MAX_CHARS % 2, 0);
    for good in ["0f", longest.as_str(), "0123456789abcdef"] {
        try_register(good, Production, TOPIC).unwrap_or_else(|error| panic!("{good}: {error:?}"));
    }
    let topic_max = "a".repeat(PUSH_TOPIC_MAX);
    for good in ["a", topic_max.as_str(), "A-Z.a-z.0-9"] {
        try_register("ab", Sandbox, good).unwrap_or_else(|error| panic!("{good}: {error:?}"));
    }
    assert_eq!(world.rows().len(), 1, "one row for the device");
    assert_eq!(world.rows()[0].environment, Sandbox);

    let too_long = "ab".repeat(PUSH_TOKEN_MAX_CHARS / 2 + 1);
    for bad in ["", "a", "abc", "AB", "0g", "ab ", too_long.as_str(), "ab\n"] {
        let message = assert_error(try_register(bad, Production, TOPIC), ErrorCode::InvalidArgument, bad);
        assert!(!message.contains(&too_long), "the value is not in the text: {message}");
        assert!(message.contains("token"), "the text names the field: {message}");
    }
    let message = assert_error(try_register("ab", Unspecified, TOPIC), ErrorCode::InvalidArgument, "no environment");
    assert!(message.contains("environment"), "the text names the field: {message}");
    // A number outside the enum, as an older or a newer phone could send.
    let outside = register_push(
        &world.store,
        &world.devices,
        &caller,
        &pb::RegisterPush {
            token: "ab".into(),
            environment: 7,
            topic: TOPIC.into(),
        },
        1,
    );
    let message = assert_error(outside, ErrorCode::InvalidArgument, "environment 7");
    assert!(message.contains("environment"), "the text names the field: {message}");
    let topic_long = "a".repeat(PUSH_TOPIC_MAX + 1);
    for bad in ["", topic_long.as_str(), "dev bastion", "dev_bastion", "dev/bastion", "d\u{e9}v"] {
        let message = assert_error(try_register("ab", Production, bad), ErrorCode::InvalidArgument, bad);
        assert!(message.contains("topic"), "the text names the field: {message}");
        assert!(bad.len() < 4 || !message.contains(bad), "the value is not in the text: {message}");
    }
    assert_eq!(world.rows()[0].token, "ab", "a refused call changes nothing");
}

/// 7.3: the payload holds the workspace name and a tool name, and nothing
/// more, as the exact bytes of 7.3.
#[test]
fn e707b_payload_is_minimal() {
    let chat = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    let mut notification = Notification {
        chat_id: chat.into(),
        workspace_name: "caracas".into(),
        kind: NotifyKind::NeedsYou,
        tool_name: "Bash".into(),
        deny_request_id: "toolu_01".into(),
    };
    assert_eq!(
        payload(HOST, &notification),
        format!(
            r#"{{"aps":{{"alert":{{"title":"caracas","body":"Asks to use Bash"}},"sound":"default","thread-id":"{chat}","category":"PW_DENY_ONLY"}},"pw":{{"v":1,"h":"{HOST}","c":"{chat}","k":"needsYou","r":"toolu_01"}}}}"#
        )
    );
    notification.deny_request_id = String::new();
    assert_eq!(
        payload(HOST, &notification),
        format!(
            r#"{{"aps":{{"alert":{{"title":"caracas","body":"Asks to use Bash"}},"sound":"default","thread-id":"{chat}"}},"pw":{{"v":1,"h":"{HOST}","c":"{chat}","k":"needsYou"}}}}"#
        )
    );
    notification.tool_name = String::new();
    notification.workspace_name = String::new();
    assert_eq!(
        payload(HOST, &notification),
        format!(
            r#"{{"aps":{{"alert":{{"title":"New workspace","body":"Needs you"}},"sound":"default","thread-id":"{chat}"}},"pw":{{"v":1,"h":"{HOST}","c":"{chat}","k":"needsYou"}}}}"#
        )
    );
    for (kind, body, k) in [
        (NotifyKind::Finished, "Finished", "finished"),
        (NotifyKind::Failed, "Failed", "failed"),
    ] {
        let done = Notification {
            chat_id: chat.into(),
            workspace_name: "lima".into(),
            kind,
            tool_name: String::new(),
            deny_request_id: String::new(),
        };
        assert_eq!(
            payload(HOST, &done),
            format!(
                r#"{{"aps":{{"alert":{{"title":"lima","body":"{body}"}},"sound":"default","thread-id":"{chat}"}},"pw":{{"v":1,"h":"{HOST}","c":"{chat}","k":"{k}"}}}}"#
            )
        );
    }
    // JSON quoting of a name.
    notification.workspace_name = "a \"b\" \\ \u{e9}".into();
    let text = payload(HOST, &notification);
    assert!(text.contains(r#""title":"a \"b\" \\ é""#), "{text}");
    let parsed: serde_json::Value = serde_json::from_str(&text).expect("JSON");
    assert_eq!(parsed["aps"]["alert"]["title"], "a \"b\" \\ \u{e9}");
}

/// 7.3: the title and the body are cut at a character boundary to their
/// limits with "…" (the cut text has the limit, the "…" included); the
/// payload stays within `APNS_PAYLOAD_MAX_BYTES`.
#[test]
fn e707b_payload_cuts_at_limits() {
    let title_of = |name: &str| {
        let note = Notification {
            chat_id: "c".into(),
            workspace_name: name.into(),
            kind: NotifyKind::Finished,
            tool_name: String::new(),
            deny_request_id: String::new(),
        };
        let parsed: serde_json::Value = serde_json::from_str(&payload(HOST, &note)).expect("JSON");
        parsed["aps"]["alert"]["title"].as_str().expect("a title").to_string()
    };
    let at_limit = "\u{e9}".repeat(PUSH_TITLE_MAX);
    assert_eq!(title_of(&at_limit), at_limit, "at the limit: not cut");
    let over = "\u{e9}".repeat(PUSH_TITLE_MAX + 1);
    assert_eq!(title_of(&over), format!("{}\u{2026}", "\u{e9}".repeat(PUSH_TITLE_MAX - 1)));

    let body_of = |tool: &str, request: &str| {
        let note = Notification {
            chat_id: "c".into(),
            workspace_name: "w".into(),
            kind: NotifyKind::NeedsYou,
            tool_name: tool.into(),
            deny_request_id: request.into(),
        };
        let text = payload(HOST, &note);
        assert!(text.len() <= APNS_PAYLOAD_MAX_BYTES, "{} bytes", text.len());
        serde_json::from_str::<serde_json::Value>(&text).expect("JSON")
    };
    let prefix = "Asks to use ";
    let tool_at_limit = "x".repeat(PUSH_BODY_MAX - prefix.chars().count());
    assert_eq!(
        body_of(&tool_at_limit, "")["aps"]["alert"]["body"],
        format!("{prefix}{tool_at_limit}")
    );
    let tool_over = format!("{tool_at_limit}\u{1f600}");
    assert_eq!(
        body_of(&tool_over, "")["aps"]["alert"]["body"],
        format!("{prefix}{}\u{2026}", &tool_at_limit[1..])
    );
    // A request ID that would pass the limit: no category and no `r`.
    let huge = body_of("Bash", &"r".repeat(APNS_PAYLOAD_MAX_BYTES));
    assert!(huge["aps"].get("category").is_none());
    assert!(huge["pw"].get("r").is_none());
    assert_eq!(huge["pw"]["k"], "needsYou");
}

/// 7.3: what one push holds: the device, its row, the identifier of 7.2 and
/// the payload.
#[tokio::test]
async fn e707b_push_fields() {
    let world = World::new();
    let phone = world.phone();
    register_push(
        &world.store,
        &world.devices,
        &ws(&phone, 1),
        &pb::RegisterPush {
            token: token(9),
            environment: pb::PushEnvironment::Sandbox as i32,
            topic: TOPIC.into(),
        },
        1,
    )
    .expect("registered");
    let fake = Fake::default();
    let mut notification = note("chat-1", NotifyKind::NeedsYou);
    notification.deny_request_id = "req-1".into();
    deliver(
        &fake,
        &world.state,
        &world.store,
        &world.devices,
        HOST,
        &notification,
        Instant::now(),
    )
    .await;
    assert_eq!(
        fake.pushes(),
        vec![Push {
            device_id: phone,
            token: token(9),
            environment: pb::PushEnvironment::Sandbox,
            topic: TOPIC.into(),
            collapse_id: "chat-1:needsYou".into(),
            payload: payload(HOST, &notification),
        }]
    );
    let finished = note("chat-1", NotifyKind::Finished);
    deliver(
        &fake,
        &world.state,
        &world.store,
        &world.devices,
        HOST,
        &finished,
        Instant::now() + NOTIFY_MIN_GAP,
    )
    .await;
    assert_eq!(fake.pushes()[0].collapse_id, "chat-1:finished");
}

/// 7.3 rule 2 and 7.4: while any connection, of any device, shows the chat
/// with the presence `active`, nobody gets a push for it.
#[tokio::test]
async fn e707b_presence_blocks_push() {
    let world = World::new();
    let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
    let mac = world.mac();
    let fake = Fake::default();
    let t0 = Instant::now();

    set_presence(&world.state, &ws(&a, 1), &presence(true, "c"));
    assert!(world.deliver(&fake, &note("c", NotifyKind::NeedsYou), t0).await.is_empty());
    // Another chat: the device that is active gets none (rule 3), the other one does.
    assert_eq!(world.deliver(&fake, &note("d", NotifyKind::Finished), t0).await, vec![b.clone()]);

    // The Mac shows chat e: nobody gets a push for e.
    set_presence(&world.state, &ws(&mac, 2), &presence(true, "e"));
    assert!(world.deliver(&fake, &note("e", NotifyKind::Failed), t0).await.is_empty());
    // The Mac is no longer active (idle, locked): e goes to the phone that is not active.
    set_presence(&world.state, &ws(&mac, 2), &presence(false, "e"));
    assert_eq!(world.deliver(&fake, &note("e", NotifyKind::Failed), t0).await, vec![b.clone()]);

    // The phone goes inactive on its connection: both get c.
    set_presence(&world.state, &ws(&a, 1), &presence(false, "c"));
    assert_eq!(world.deliver(&fake, &note("c", NotifyKind::NeedsYou), t0).await, sorted(vec![a, b]));
}

/// 7.3 rule 3 and 7.4: a device with an open connection whose presence is
/// `active` gets no push, whatever chat it shows; the presence ends with
/// its connection.
#[tokio::test]
async fn e707b_active_device_gets_no_push() {
    let world = World::new();
    let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
    let fake = Fake::default();
    let t0 = Instant::now();
    let step = |n: u32| t0 + NOTIFY_MIN_GAP * n;

    set_presence(&world.state, &ws(&a, 1), &presence(true, ""));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), step(0)).await,
        vec![b.clone()]
    );
    connection_closed(&world.state, &ws(&a, 1));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), step(1)).await,
        sorted(vec![a.clone(), b.clone()])
    );

    // Two connections of one device: one active one is enough.
    set_presence(&world.state, &ws(&a, 2), &presence(false, "x"));
    set_presence(&world.state, &ws(&a, 3), &presence(true, "x"));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), step(2)).await,
        vec![b.clone()]
    );
    connection_closed(&world.state, &ws(&a, 3));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), step(3)).await,
        sorted(vec![a.clone(), b.clone()])
    );

    // The last presence of a connection counts.
    set_presence(&world.state, &ws(&a, 2), &presence(true, "x"));
    set_presence(&world.state, &ws(&a, 2), &presence(false, "x"));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), step(4)).await,
        sorted(vec![a, b])
    );
}

/// 7.3 rule 4: a device gets at most one push for a chat in
/// `NOTIFY_MIN_GAP`; another chat or another device has its own time.
#[tokio::test]
async fn e707b_gap_per_device() {
    let world = World::new();
    let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
    let fake = Fake::default();
    let t0 = Instant::now();
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), t0).await,
        sorted(vec![a.clone(), b.clone()])
    );
    let just_before = t0 + NOTIFY_MIN_GAP - Duration::from_millis(1);
    assert!(world.deliver(&fake, &note("c", NotifyKind::Finished), just_before).await.is_empty());
    assert_eq!(
        world.deliver(&fake, &note("d", NotifyKind::Finished), just_before).await,
        sorted(vec![a.clone(), b.clone()])
    );
    let c = world.registered(&token(3));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::Failed), just_before).await,
        vec![c.clone()]
    );
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::Failed), t0 + NOTIFY_MIN_GAP).await,
        sorted(vec![a, b])
    );
}

/// 7.3 rule 1 and 12.2: the row of a device that is revoked, gone from
/// `devices.json` or a token device is removed, at a start and when a push
/// would go to it.
#[tokio::test]
async fn e707b_revoked_rows_removed() {
    let world = World::new();
    let (a, b, r) = (
        world.registered(&token(1)),
        world.registered(&token(2)),
        world.registered(&token(3)),
    );
    world.devices.revoke(&r).expect("revoke");
    let unknown = new_id();
    let mac = world.mac();
    for device in [&unknown, &mac] {
        world
            .store
            .lock()
            .expect("lock")
            .put_push_target(&PushTargetRow {
                device_id: device.clone(),
                token: token(4),
                environment: pb::PushEnvironment::Production,
                topic: TOPIC.into(),
                updated_ms: 1,
            })
            .expect("a row from before");
    }
    // A phone made a token device again (`bastion token new --device`).
    let again = world.registered(&token(5));
    world.devices.issue(&again, "now a token").expect("a token device");
    assert_eq!(world.rows().len(), 6);

    forget_push_of_revoked(&world.store, &world.devices).expect("at the start");
    assert_eq!(world.row_ids(), sorted(vec![a.clone(), b.clone()]));

    // Revoked while the engine runs: the push removes the row, and does not go.
    world.devices.revoke(&b).expect("revoke");
    let fake = Fake::default();
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), Instant::now()).await,
        vec![a.clone()]
    );
    assert_eq!(world.row_ids(), vec![a]);
}

/// 7.3, "Answers": a token that is gone removes its row; any other answer
/// keeps it.
#[tokio::test]
async fn e707b_gone_token_removes_row() {
    let world = World::new();
    let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
    let c = world.registered(&token(3));
    let fake = Fake::default();
    fake.answer(&token(1), Ok(PushAnswer::Gone));
    fake.answer(
        &token(2),
        Err(PushError::Refused {
            status: 500,
            reason: "InternalServerError".into(),
        }),
    );
    fake.answer(&token(3), Err(PushError::Connection("timed out".into())));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), Instant::now()).await,
        sorted(vec![a, b.clone(), c.clone()])
    );
    assert_eq!(world.row_ids(), sorted(vec![b, c]));
}

/// 7.3 rule 1 and 12.2: a devices file that cannot be read removes no row,
/// at a start or at a push, and nothing is sent: one bad read must not take
/// the pushes of every phone away.
#[tokio::test]
async fn e707b_unreadable_devices_file_keeps_rows() {
    let world = World::new();
    let (a, b) = (world.registered(&token(1)), world.registered(&token(2)));
    std::fs::write(world.dir.path().join("state/devices.json"), "{ half").expect("a broken file");
    assert!(
        forget_push_of_revoked(&world.store, &world.devices).is_err(),
        "the start says that it could not read the file"
    );
    assert_eq!(world.row_ids(), sorted(vec![a.clone(), b.clone()]));
    let fake = Fake::default();
    assert!(
        world
            .deliver(&fake, &note("c", NotifyKind::NeedsYou), Instant::now())
            .await
            .is_empty()
    );
    assert_eq!(world.row_ids(), sorted(vec![a, b]), "no row removed");
}

/// A sender whose push to the first token makes the device register a new
/// token while the push is on its way, and then hears that the old one is
/// gone. It also checks that `deliver` does not hold the store lock across
/// `send`.
struct Replacer {
    store: SharedStore,
    devices: DeviceStore,
    device_id: String,
    sent: Mutex<Vec<String>>,
}

impl PushSender for Replacer {
    fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send {
        assert!(self.store.try_lock().is_ok(), "the store lock is held across send");
        register_push(&self.store, &self.devices, &ws(&self.device_id, 1), &register(&token(9)), 20).expect("a new token");
        self.sent.lock().expect("lock").push(push.token);
        async { Ok(PushAnswer::Gone) }
    }
}

/// 7.3, "Answers", through `deliver`: a token that is gone removes the row
/// only while it still holds that token; a newer token stays.
#[tokio::test]
async fn e707b_gone_keeps_a_newer_token() {
    let world = World::new();
    let phone = world.registered(&token(1));
    let replacer = Replacer {
        store: world.store.clone(),
        devices: world.devices.clone(),
        device_id: phone.clone(),
        sent: Mutex::new(Vec::new()),
    };
    deliver(
        &replacer,
        &world.state,
        &world.store,
        &world.devices,
        HOST,
        &note("c", NotifyKind::NeedsYou),
        Instant::now(),
    )
    .await;
    assert_eq!(*replacer.sent.lock().expect("lock"), vec![token(1)]);
    let rows = world.rows();
    assert_eq!(rows.len(), 1);
    assert_eq!(
        (rows[0].device_id.as_str(), rows[0].token.as_str()),
        (phone.as_str(), token(9).as_str())
    );
}

/// 7.4: a caller with no connection (0, a call of `Upper::execute`) keeps
/// no presence: nothing would ever end it.
#[tokio::test]
async fn e707b_presence_of_connection_0_is_ignored() {
    let world = World::new();
    let phone = world.registered(&token(1));
    let fake = Fake::default();
    set_presence(&world.state, &ws(&phone, 0), &presence(true, "c"));
    assert_eq!(
        world.deliver(&fake, &note("c", NotifyKind::NeedsYou), Instant::now()).await,
        vec![phone]
    );
}

/// 12.2: a row's `Debug` names its token by its first 8 characters only
/// (7.3: a log line never holds a whole device token). Of the shared change
/// S7d, which writes that `Debug`: it passes now.
#[test]
fn s7d_row_debug_hides_the_token() {
    let row = PushTargetRow {
        device_id: "d".into(),
        token: token(0xab),
        environment: pb::PushEnvironment::Sandbox,
        topic: TOPIC.into(),
        updated_ms: 1,
    };
    let text = format!("{row:?}");
    assert!(!text.contains(&token(0xab)[..9]), "{text}");
    assert!(text.contains("abababab"), "{text}");
}
