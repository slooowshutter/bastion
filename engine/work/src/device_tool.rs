//! Cards E415a and E415b (lead). The device tool on the host
//! (CONTRACTS-4.md section 14): the registration of a device and its
//! `device` stream (E415a), and a call of the hub tool `device_run` with the
//! answers of the device (E415b).
//!
//! The device is always `Caller.device_id` of the connection, never a field
//! of a command. The local socket and the device `cli` are refused. The host
//! never opens a connection to a device: it only answers on the device's own
//! stream. Requests are kept in memory only (W14).

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use pitwall_agent::hub::CallOutcome;
use pitwall_core::limits::{DEVICE_NAME_MAX, DEVICE_PENDING_MAX, DEVICES_MAX};
use pitwall_core::{EngineError, not_built};
use pitwall_net::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::host_event::Event;
use pitwall_store::{DeviceToolRow, Store, StoreError};
use pitwall_term::registry::{Caller, DeviceSubscription};
use serde_json::Value;
use tokio::sync::{mpsc, oneshot};

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, now_ms};
use crate::tool_memory::ToolMemory;

/// At most `DEVICE_PENDING_MAX` requests of a device wait, and each gives at
/// most two events (the request and its `cancelled`).
const DEVICE_EVENTS_QUEUE: usize = DEVICE_PENDING_MAX * 2;

/// One live subscription of a `device` stream.
struct Subscriber {
    id: u64,
    #[allow(dead_code)] // Card E415b sends the requests on it.
    events: mpsc::Sender<pb::device_event::Event>,
    /// Dropped by `unregister_device`: the watcher then drops its sender too,
    /// so the receiver gets `None`.
    _stop: oneshot::Sender<()>,
}

/// The devices that hold a `device` stream, and the requests that wait.
pub(crate) struct DeviceTools {
    /// The subscriptions of each device ID. A device with one or more is `connected`.
    streams: Mutex<HashMap<String, Vec<Subscriber>>>,
    next_id: AtomicU64,
}

impl DeviceTools {
    pub(crate) fn new() -> DeviceTools {
        DeviceTools {
            streams: Mutex::new(HashMap::new()),
            next_id: AtomicU64::new(1),
        }
    }

    fn streams(&self) -> Result<std::sync::MutexGuard<'_, HashMap<String, Vec<Subscriber>>>, StoreError> {
        // A store closure returns `StoreError`; a poisoned lock is internal.
        self.streams
            .lock()
            .map_err(|_| StoreError::Corrupt("the lock of the device streams is poisoned".into()))
    }

    fn is_connected(streams: &HashMap<String, Vec<Subscriber>>, device_id: &str) -> bool {
        streams.get(device_id).is_some_and(|subs| !subs.is_empty())
    }
}

/// The local socket, the device `cli` and a caller with no device have no device tool.
fn check_caller(caller: &Caller) -> Result<(), EngineError> {
    if caller.local || caller.device_id.is_empty() || caller.device_id == CLI_DEVICE_ID {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "the device tool is only for a device over the tailnet",
        ));
    }
    Ok(())
}

/// 14.2 rule 3: 1 to `DEVICE_NAME_MAX` characters, no control character.
fn check_name(name: &str) -> Result<(), EngineError> {
    let count = name.chars().count();
    if count == 0 || count > DEVICE_NAME_MAX {
        return Err(EngineError::invalid(format!("a device name has 1 to {DEVICE_NAME_MAX} characters")));
    }
    if name.chars().any(char::is_control) {
        return Err(EngineError::invalid("a device name has no control character"));
    }
    Ok(())
}

fn device_pb(row: &DeviceToolRow, connected: bool) -> pb::DeviceTool {
    pb::DeviceTool {
        device_id: row.device_id.clone(),
        name: row.name.clone(),
        connected,
        paired_ms: row.paired_ms,
        seen_ms: row.seen_ms,
    }
}

/// The devices of the store with `connected`, by name with no case (the
/// order of `Store::device_tools`), written to `memory` too.
fn devices_now(
    store: &Store,
    streams: &HashMap<String, Vec<Subscriber>>,
    memory: Option<&ToolMemory>,
) -> Result<Vec<pb::DeviceTool>, StoreError> {
    let list: Vec<pb::DeviceTool> = store
        .device_tools()?
        .iter()
        .map(|row| device_pb(row, DeviceTools::is_connected(streams, &row.device_id)))
        .collect();
    if let Some(memory) = memory {
        memory.set_devices(list.iter().map(|d| (d.name.clone(), d.connected)).collect());
    }
    Ok(list)
}

impl Engine {
    /// E415a. `register_device` (14.2 rule 3): the name is 1 to
    /// `DEVICE_NAME_MAX` characters with no control character, unique with
    /// no case (`ALREADY_EXISTS`); at most `DEVICES_MAX` devices
    /// (`LIMIT_EXCEEDED`); the local socket and the device `cli` are
    /// `FAILED_PRECONDITION`. Safe to repeat: it updates the name. Writes the
    /// row and `ToolMemory` in one store closure (`tool_memory()` got
    /// before it), then sends `device_upserted` with the list of the
    /// snapshot, then, for a new row only, `self.tools_changed("", "")`.
    pub(crate) async fn register_device(&self, caller: &Caller, register: pb::RegisterDevice) -> Result<pb::DeviceTool, EngineError> {
        check_caller(caller)?;
        check_name(&register.name)?;
        let memory = self.tool_memory().await?;
        let device_id = caller.device_id.as_str();
        let (device, list, new) = self.store(|s| {
            let rows = s.device_tools()?;
            let existing = rows.iter().find(|row| row.device_id == device_id);
            if existing.is_none() && rows.len() >= DEVICES_MAX {
                return Err(StoreError::Full(format!("at most {DEVICES_MAX} devices on a host")));
            }
            let row = DeviceToolRow {
                device_id: device_id.to_string(),
                name: register.name.clone(),
                paired_ms: existing.map_or_else(now_ms, |row| row.paired_ms),
                seen_ms: existing.map_or(0, |row| row.seen_ms),
            };
            s.upsert_device_tool(&row)?;
            let streams = self.inner.devices.streams()?;
            let list = devices_now(s, &streams, Some(memory))?;
            let device = device_pb(&row, DeviceTools::is_connected(&streams, device_id));
            Ok((device, list, existing.is_none()))
        })?;
        let event = device.clone();
        self.registry().publish(|snapshot| {
            snapshot.devices = list.clone();
            Some(Event::DeviceUpserted(event.clone()))
        });
        if new {
            self.tools_changed("", "");
        }
        Ok(device)
    }

    /// E415a. `unregister_device` (14.2 rule 4): removes the row, ends every
    /// request of the device that waits ("<name> turned the device tool
    /// off."), ends its `device` stream, sends `device_removed`, then
    /// `self.tools_changed("", "")`.
    pub(crate) async fn unregister_device(&self, caller: &Caller) -> Result<(), EngineError> {
        check_caller(caller)?;
        let memory = self.tool_memory().await?;
        let device_id = caller.device_id.as_str();
        let removed = self.store(|s| {
            let removed = s.remove_device_tool(device_id)?;
            // Dropping the subscribers ends the streams (the watchers see
            // their stop) in the same step as the row, so no subscribe
            // slips in between.
            let mut streams = self.inner.devices.streams()?;
            streams.remove(device_id);
            let list = devices_now(s, &streams, Some(memory))?;
            Ok(removed.then_some(list))
        })?;
        // Safe to repeat: no row, nothing to tell.
        let Some(list) = removed else { return Ok(()) };
        let id = device_id.to_string();
        self.registry().publish(|snapshot| {
            snapshot.devices = list.clone();
            Some(Event::DeviceRemoved(pb::Removed { id: id.clone() }))
        });
        self.tools_changed("", "");
        Ok(())
    }

    /// E415a. A subscribe of the `device` stream (section 2): the requests
    /// that wait for this device, then each event. A device that did not
    /// register, the local socket and the device `cli`: `FAILED_PRECONDITION`.
    /// `connected` is true while the subscription lives; its end is seen by
    /// `Sender::closed`, and then `seen_ms` is written and `device_upserted` sent.
    pub(crate) async fn watch_device(&self, caller: &Caller) -> Result<DeviceSubscription, EngineError> {
        check_caller(caller)?;
        let memory = self.tool_memory().await?;
        let device_id = caller.device_id.as_str();
        let (sender, receiver) = mpsc::channel(DEVICE_EVENTS_QUEUE);
        let (stop, stopped) = oneshot::channel();
        let id = self.inner.devices.next_id.fetch_add(1, Ordering::Relaxed);
        let watcher = sender.clone();
        let found = self.store(|s| {
            if !s.device_tools()?.iter().any(|row| row.device_id == device_id) {
                return Ok(None);
            }
            s.set_device_seen(device_id, now_ms())?;
            let mut streams = self.inner.devices.streams()?;
            streams.entry(device_id.to_string()).or_default().push(Subscriber {
                id,
                events: sender,
                _stop: stop,
            });
            let list = devices_now(s, &streams, Some(memory))?;
            Ok(Some(list))
        })?;
        let Some(list) = found else {
            return Err(EngineError::new(
                ErrorCode::FailedPrecondition,
                "this device did not turn the device tool on",
            ));
        };
        self.publish_device(device_id, list);
        tokio::spawn(watch_end(Arc::downgrade(&self.inner), device_id.to_string(), id, watcher, stopped));
        Ok(DeviceSubscription {
            reset: pb::DeviceReset::default(),
            events: receiver,
        })
    }

    /// E415a. The devices for `HostSnapshot.devices`, by name with no case.
    #[allow(dead_code)] // The snapshot of card E419 reads it.
    pub(crate) async fn device_snapshot(&self) -> Result<Vec<pb::DeviceTool>, EngineError> {
        self.store(|s| devices_now(s, &*self.inner.devices.streams()?, None))
    }

    /// E415a. A device whose token was revoked, or is not in the devices
    /// file (`DeviceStore` of `pitwall_net`, at `paths.devices_file()`), loses
    /// its row (14.2 rule 4). `start_with` calls it at each start, before
    /// the snapshot (P4.0); ToolMemory is not loaded yet then. An error is
    /// logged, and the start goes on.
    pub(crate) async fn forget_revoked_devices(&self) {
        let rows = match self.store(|s| s.device_tools()) {
            Ok(rows) if rows.is_empty() => return,
            Ok(rows) => rows,
            Err(error) => {
                tracing::error!(%error, "the devices of the device tool cannot be read");
                return;
            }
        };
        let file = self.paths().devices_file();
        let ids: Vec<String> = rows.into_iter().map(|row| row.device_id).collect();
        // The devices file is read from the disk: not on the async threads.
        let revoked = tokio::task::spawn_blocking(move || {
            let devices = DeviceStore::open(&file)?;
            // `DeviceStore` shows a revoked mark whatever the token; an
            // empty token never passes, so the ID is not checked here. A
            // device that is not in the file at all goes too (14.2 rule 4).
            Ok::<_, EngineError>(
                ids.into_iter()
                    .filter(|id| devices.check(id, "") == DeviceCheck::Revoked || !devices.known(id))
                    .collect::<Vec<_>>(),
            )
        })
        .await;
        let revoked = match revoked {
            Ok(Ok(revoked)) => revoked,
            Ok(Err(error)) => {
                tracing::error!(%error, "the devices file cannot be read, no device row is removed");
                return;
            }
            Err(error) => {
                tracing::error!(%error, "the read of the devices file failed, no device row is removed");
                return;
            }
        };
        for device_id in revoked {
            match self.store(|s| s.remove_device_tool(&device_id)) {
                Ok(_) => tracing::info!(device = %device_id, "a revoked or unknown device lost its device tool"),
                Err(error) => tracing::error!(%error, device = %device_id, "the row of a revoked or unknown device cannot be removed"),
            }
        }
    }

    /// `device_upserted` for one device, with the list of the snapshot.
    fn publish_device(&self, device_id: &str, list: Vec<pb::DeviceTool>) {
        let Some(device) = list.iter().find(|d| d.device_id == device_id).cloned() else {
            return;
        };
        self.registry().publish(|snapshot| {
            snapshot.devices = list.clone();
            Some(Event::DeviceUpserted(device.clone()))
        });
    }

    /// E415b. `answer_device_run` (14.3 rule 7): only for a request that
    /// waits and that was sent to the device of `caller.device_id`. Any other
    /// `request_id`: `done`, and nothing changes. `UNSPECIFIED`; `FAILED`
    /// without `result.error`; no `result` for `RUN_ONCE`, `ALWAYS` or
    /// `ALLOWED_BY_LIST`; a result above `DEVICE_OUTPUT_MAX_BYTES`:
    /// `INVALID_ARGUMENT`.
    pub(crate) async fn answer_device_run(&self, caller: &Caller, answer: pb::AnswerDeviceRun) -> Result<(), EngineError> {
        let _ = (caller, answer);
        not_built("E415b")
    }

    /// E415b. One call of `device_run` of `chat` (14.3), with the result
    /// texts of 14.7. `None`: the call ended by one of the ways of 5.3 (the
    /// device gets the event `cancelled`, and no reply is written). The log
    /// holds the length of the command, never the command or the output.
    pub(crate) async fn device_run(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let _ = (chat, arguments, guard);
        not_built("E415b")
    }
}

/// Waits for the end of one subscription: the receiver dropped
/// (`Sender::closed`), or `unregister_device` dropped its stop. At the first,
/// the last subscription of a device writes `seen_ms` and sends
/// `device_upserted` with `connected` false. It holds the engine weakly, so
/// a live stream does not keep a stopped engine.
async fn watch_end(
    engine: std::sync::Weak<crate::engine::Inner>,
    device_id: String,
    id: u64,
    sender: mpsc::Sender<pb::device_event::Event>,
    stopped: oneshot::Receiver<()>,
) {
    tokio::select! {
        () = sender.closed() => {}
        _ = stopped => return,
    }
    drop(sender);
    let Some(inner) = engine.upgrade() else { return };
    let engine = Engine { inner };
    let ended = async {
        let memory = engine.tool_memory().await?;
        engine.store(|s| {
            let mut streams = engine.inner.devices.streams()?;
            let Some(subs) = streams.get_mut(&device_id) else { return Ok(None) };
            let before = subs.len();
            subs.retain(|sub| sub.id != id);
            // Gone already (unregistered), or another subscription still holds it.
            if subs.len() == before || !subs.is_empty() {
                return Ok(None);
            }
            streams.remove(&device_id);
            s.set_device_seen(&device_id, now_ms())?;
            Ok(Some(devices_now(s, &streams, Some(memory))?))
        })
    };
    match ended.await {
        Ok(Some(list)) => engine.publish_device(&device_id, list),
        Ok(None) => {}
        Err(error) => tracing::error!(%error, device = %device_id, "the end of a device stream cannot be written"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn caller(device_id: &str, local: bool) -> Caller {
        Caller {
            device_id: device_id.to_string(),
            local,
            connection: 1,
        }
    }

    #[test]
    fn e415a_only_a_device_over_the_tailnet() {
        let id = pitwall_protocol::ids::new_id();
        assert!(check_caller(&caller(&id, false)).is_ok());
        for refused in [caller(&id, true), caller("", false), caller(CLI_DEVICE_ID, false)] {
            let error = check_caller(&refused).expect_err("refused");
            assert_eq!(error.code, ErrorCode::FailedPrecondition, "{refused:?}");
        }
    }

    #[test]
    fn e415a_names_count_characters_and_refuse_controls() {
        assert!(check_name("a").is_ok());
        assert!(check_name(&"x".repeat(DEVICE_NAME_MAX)).is_ok());
        for bad in [String::new(), "x".repeat(DEVICE_NAME_MAX + 1), "a\tb".into(), "a\u{85}b".into()] {
            let error = check_name(&bad).expect_err("a bad name");
            assert_eq!(error.code, ErrorCode::InvalidArgument, "{bad:?}");
        }
    }
}
