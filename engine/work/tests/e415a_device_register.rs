//! Card E415a: the device tool on the host, its registration and its
//! `device` stream (CONTRACTS-4.md sections 2 and 14.2). A fake device is a
//! `Caller` with a device ID of its own and `local` false; the test sends its
//! commands through `Upper::execute_from` and subscribes with
//! `Upper::watch_device`. No network.

mod common;
mod support;

use std::time::{Duration, Instant};

use bastion_core::limits::{DEVICE_NAME_MAX, DEVICES_MAX};
use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event as HostEvent;
use bastion_term::registry::{Caller, DeviceSubscription, HostSubscription, Upper};
use support::{P4World, PATIENCE, cli, device, local_app};

fn register_body(name: &str) -> Body {
    Body::RegisterDevice(pb::RegisterDevice { name: name.to_string() })
}

async fn register(w: &P4World, caller: &Caller, name: &str) -> Result<pb::DeviceTool, pb::Error> {
    match w.exec(caller, register_body(name)).await {
        Ok(Outcome::Device(device)) => Ok(device),
        Ok(other) => panic!("register_device: {other:?}"),
        Err(error) => Err(error),
    }
}

async fn registered(w: &P4World, caller: &Caller, name: &str) -> pb::DeviceTool {
    register(w, caller, name)
        .await
        .unwrap_or_else(|error| panic!("register_device {name}: {error:?}"))
}

async fn unregister(w: &P4World, caller: &Caller) -> Result<Outcome, pb::Error> {
    w.exec(caller, Body::UnregisterDevice(pb::UnregisterDevice {})).await
}

async fn watch(w: &P4World, caller: &Caller) -> DeviceSubscription {
    match Upper::watch_device(&w.engine, caller).await {
        Ok(subscription) => subscription,
        Err(error) => panic!("watch_device: {error}"),
    }
}

async fn watch_refused(w: &P4World, caller: &Caller) {
    match Upper::watch_device(&w.engine, caller).await {
        Ok(_) => panic!("the device stream was given"),
        Err(error) => assert_eq!(error.code, ErrorCode::FailedPrecondition, "{error}"),
    }
}

/// The next event of the `host` stream that `pick` takes.
async fn next_host<T>(host: &mut HostSubscription, what: &str, pick: impl Fn(HostEvent) -> Option<T>) -> T {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match tokio::time::timeout(left, host.events.recv()).await {
            Ok(Ok((_, event))) => {
                if let Some(found) = pick(event) {
                    return found;
                }
            }
            Ok(Err(error)) => panic!("the host stream ended: {error}"),
            Err(_) => panic!("no {what} came"),
        }
    }
}

fn upserted(device_id: &str) -> impl Fn(HostEvent) -> Option<pb::DeviceTool> + '_ {
    move |event| match event {
        HostEvent::DeviceUpserted(device) if device.device_id == device_id => Some(device),
        _ => None,
    }
}

fn rows(w: &P4World) -> Vec<bastion_store::DeviceToolRow> {
    w.stored(|s| s.device_tools())
}

/// A chat of the world, to read its tools panel.
async fn chat_tools(w: &P4World, chat_id: &str) -> pb::ChatTools {
    let list = Body::ListChatTools(pb::ListChatTools {
        chat_id: chat_id.to_string(),
    });
    match w.run(list).await {
        Ok(Outcome::ChatTools(tools)) => tools,
        other => panic!("list_chat_tools: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_register_and_rename() {
    let w = P4World::new().await;
    let mut host = w.host();
    let mac = device(&new_id());
    let first = registered(&w, &mac, "studio").await;
    assert_eq!(first.device_id, mac.device_id, "the device is the one of the connection");
    assert_eq!(first.name, "studio");
    assert!(first.paired_ms > 0);
    assert!(!first.connected, "no stream yet");
    let event = next_host(&mut host, "device_upserted", upserted(&mac.device_id)).await;
    assert_eq!(event, first);
    // The same device again: safe to repeat, and a new name.
    let again = registered(&w, &mac, "Studio Mac").await;
    assert_eq!(again.device_id, mac.device_id);
    assert_eq!(again.name, "Studio Mac");
    assert_eq!(again.paired_ms, first.paired_ms, "a new name is no new pairing");
    let event = next_host(&mut host, "device_upserted", upserted(&mac.device_id)).await;
    assert_eq!(event.name, "Studio Mac");
    let rows = rows(&w);
    assert_eq!(rows.len(), 1, "{rows:?}");
    assert_eq!(
        (rows[0].device_id.as_str(), rows[0].name.as_str()),
        (mac.device_id.as_str(), "Studio Mac")
    );
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_register_refused_on_local_socket() {
    let w = P4World::new().await;
    let app = local_app();
    let error = register(&w, &app, "studio").await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    let error = unregister(&w, &app).await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    watch_refused(&w, &app).await;
    assert!(rows(&w).is_empty());
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_register_refused_for_the_cli() {
    let w = P4World::new().await;
    // The device `cli` on the local socket, and with its ID over the tailnet.
    let tailnet_cli = Caller { local: false, ..cli() };
    for caller in [cli(), tailnet_cli] {
        let error = register(&w, &caller, "studio").await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{caller:?}");
        let error = unregister(&w, &caller).await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{caller:?}");
        watch_refused(&w, &caller).await;
    }
    assert!(rows(&w).is_empty());
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_name_clash_with_no_case() {
    let w = P4World::new().await;
    let (one, two) = (device(&new_id()), device(&new_id()));
    registered(&w, &one, "Studio").await;
    let error = register(&w, &two, "studio").await.expect_err("the name is taken");
    assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
    registered(&w, &two, "Laptop").await;
    let error = register(&w, &one, "LAPTOP").await.expect_err("the name is taken");
    assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
    // A device may change the case of its own name.
    assert_eq!(registered(&w, &one, "STUDIO").await.name, "STUDIO");
    let mut names: Vec<String> = rows(&w).into_iter().map(|row| row.name).collect();
    names.sort();
    assert_eq!(names, ["Laptop", "STUDIO"]);
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_devices_max_and_name_limit() {
    let w = P4World::new().await;
    let mac = device(&new_id());
    // Characters, not bytes: 'é' is two bytes.
    let longest = "é".repeat(DEVICE_NAME_MAX);
    assert_eq!(registered(&w, &mac, &longest).await.name, longest);
    for name in [
        "é".repeat(DEVICE_NAME_MAX + 1),
        String::new(),
        "studio\nmac".to_string(),
        "studio\u{7}".to_string(),
    ] {
        let error = register(&w, &mac, &name).await.expect_err("a bad name");
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{name:?}");
    }
    let mut devices = vec![mac.clone()];
    for n in 1..DEVICES_MAX {
        let next = device(&new_id());
        registered(&w, &next, &format!("mac {n}")).await;
        devices.push(next);
    }
    let error = register(&w, &device(&new_id()), "one more").await.expect_err("full");
    assert_eq!(error.code, ErrorCode::LimitExceeded as i32);
    assert_eq!(rows(&w).len(), DEVICES_MAX);
    // A device that is there may still register again.
    registered(&w, &devices[3], "renamed").await;
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_subscribe_gets_the_reset() {
    let w = P4World::new().await;
    let mut host = w.host();
    let mac = device(&new_id());
    registered(&w, &mac, "studio").await;
    let subscription = watch(&w, &mac).await;
    assert!(subscription.reset.pending.is_empty(), "{:?}", subscription.reset);
    // A second subscribe gets the reset again: the stream has no position.
    let other = watch(
        &w,
        &Caller {
            connection: support::connection(),
            ..mac.clone()
        },
    )
    .await;
    assert!(other.reset.pending.is_empty());
    let event = next_host(&mut host, "device_upserted", |event| match event {
        HostEvent::DeviceUpserted(device) if device.connected => Some(device),
        _ => None,
    })
    .await;
    assert_eq!(event.device_id, mac.device_id);
    drop((subscription, other));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_subscribe_without_register_fails() {
    let w = P4World::new().await;
    watch_refused(&w, &device(&new_id())).await;
    watch_refused(&w, &local_app()).await;
    watch_refused(&w, &cli()).await;
    // After `unregister_device` too.
    let mac = device(&new_id());
    registered(&w, &mac, "studio").await;
    assert!(matches!(unregister(&w, &mac).await, Ok(Outcome::Done(_))));
    watch_refused(&w, &mac).await;
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_connected_and_seen() {
    let w = P4World::new().await;
    let mut host = w.host();
    let mac = device(&new_id());
    registered(&w, &mac, "studio").await;
    assert_eq!(rows(&w)[0].seen_ms, 0, "never connected");
    let subscription = watch(&w, &mac).await;
    let on = next_host(&mut host, "connected", |event| match event {
        HostEvent::DeviceUpserted(device) if device.connected => Some(device),
        _ => None,
    })
    .await;
    let seen_at_subscribe = rows(&w)[0].seen_ms;
    assert!(seen_at_subscribe > 0, "seen_ms is written at the subscribe");
    assert!(on.seen_ms > 0);
    tokio::time::sleep(Duration::from_millis(20)).await;
    // The device drops its stream: the engine sees it by `Sender::closed`.
    drop(subscription);
    let off = next_host(&mut host, "not connected", |event| match event {
        HostEvent::DeviceUpserted(device) if !device.connected => Some(device),
        _ => None,
    })
    .await;
    assert_eq!(off.device_id, mac.device_id);
    assert!(off.seen_ms >= seen_at_subscribe);
    assert!(rows(&w)[0].seen_ms >= seen_at_subscribe, "seen_ms is written at the end");
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_unregister_ends_the_stream() {
    let w = P4World::new().await;
    let mut host = w.host();
    let mac = device(&new_id());
    registered(&w, &mac, "studio").await;
    let mut subscription = watch(&w, &mac).await;
    assert!(matches!(unregister(&w, &mac).await, Ok(Outcome::Done(_))));
    let end = tokio::time::timeout(PATIENCE, subscription.events.recv())
        .await
        .expect("the stream ends in time");
    assert!(end.is_none(), "the stream ends with None: {end:?}");
    let removed = next_host(&mut host, "device_removed", |event| match event {
        HostEvent::DeviceRemoved(removed) => Some(removed),
        _ => None,
    })
    .await;
    assert_eq!(removed.id, mac.device_id);
    assert!(rows(&w).is_empty());
    // Safe to repeat.
    assert!(matches!(unregister(&w, &mac).await, Ok(Outcome::Done(_))));
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_revoked_device_is_forgotten() {
    let mut w = P4World::new().await;
    let devices = DeviceStore::open(&w.paths().devices_file()).expect("the device store");
    let (gone, kept) = (device(&new_id()), device(&new_id()));
    devices.issue(&gone.device_id, "gone").expect("a token");
    devices.issue(&kept.device_id, "kept").expect("a token");
    registered(&w, &gone, "gone").await;
    registered(&w, &kept, "kept").await;
    devices.revoke(&gone.device_id).expect("revoke");
    // The next start of the engine reads the devices file again.
    w.restart().await;
    let names: Vec<String> = rows(&w).into_iter().map(|row| row.name).collect();
    assert_eq!(names, ["kept"]);
    watch_refused(&w, &gone).await;
    w.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e415a_snapshot_and_memory_have_the_devices() {
    let w = P4World::new().await;
    let workspace = w.workspace("plain").await;
    let chat_id = w.chat(&workspace.workspace_id).await.chat_id;
    // No device: `device_run` is not in the list at all (10.4 rule 3).
    let tools = chat_tools(&w, &chat_id).await;
    assert!(tools.tools.iter().all(|row| row.key != "hub:device_run"), "{tools:?}");
    let (beta, alpha) = (device(&new_id()), device(&new_id()));
    registered(&w, &beta, "beta").await;
    registered(&w, &alpha, "Alpha").await;
    // The snapshot: by name with no case.
    let snapshot = w.host().snapshot;
    let names: Vec<&str> = snapshot.devices.iter().map(|d| d.name.as_str()).collect();
    assert_eq!(names, ["Alpha", "beta"]);
    assert!(snapshot.devices.iter().all(|d| !d.connected));
    // The memory of the hub has them: `device_run` is offered now.
    let tools = chat_tools(&w, &chat_id).await;
    let row = tools
        .tools
        .iter()
        .find(|row| row.key == "hub:device_run")
        .expect("the row of device_run");
    assert!(row.offered, "{row:?}");
    let _stream = watch(&w, &alpha).await;
    let deadline = Instant::now() + PATIENCE;
    while !w.host().snapshot.devices.iter().any(|d| d.name == "Alpha" && d.connected) {
        assert!(Instant::now() < deadline, "the snapshot never showed the device connected");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    w.stop().await;
}

/// Code check 2, finding 12: the store's NOCASE folds A-Z only, and
/// `device_run` folds every letter. So `émile` is refused next to `Émile`;
/// the old code took both, and a call could reach the device it did not name.
#[tokio::test(flavor = "multi_thread")]
async fn e415a_name_clash_folds_every_letter() {
    let w = P4World::new().await;
    let (one, two) = (device(&new_id()), device(&new_id()));
    registered(&w, &one, "Émile").await;
    let error = register(&w, &two, "émile").await.expect_err("the name is taken");
    assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
    assert_eq!(registered(&w, &one, "ÉMILE").await.name, "ÉMILE");
    w.stop().await;
}
