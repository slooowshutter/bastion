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
use std::time::{Duration, Instant};

use bastion_agent::hub::CallOutcome;
use bastion_core::EngineError;
use bastion_core::limits::{
    DEVICE_COMMAND_MAX_BYTES, DEVICE_CWD_MAX_BYTES, DEVICE_NAME_MAX, DEVICE_OUTPUT_MAX_BYTES, DEVICE_PENDING_MAX,
    DEVICE_RUN_DEFAULT_TIMEOUT, DEVICE_RUN_MAX_TIMEOUT, DEVICES_MAX,
};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{DeviceDecision, ErrorCode};
use bastion_store::{DeviceToolRow, Store, StoreError};
use bastion_term::registry::{Caller, DeviceSubscription};
use serde_json::Value;
use tokio::sync::{mpsc, oneshot};

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, now_ms};
use crate::helpers::lock;
use crate::tool_memory::{ChatFacts, ToolMemory};

/// At most `DEVICE_PENDING_MAX` requests of a device wait, and each gives at
/// most two events (the request and its `cancelled`).
const DEVICE_EVENTS_QUEUE: usize = DEVICE_PENDING_MAX * 2;

/// One live subscription of a `device` stream.
struct Subscriber {
    id: u64,
    events: mpsc::Sender<pb::device_event::Event>,
    /// Dropped by `unregister_device`: the watcher then drops its sender too,
    /// so the receiver gets `None`.
    _stop: oneshot::Sender<()>,
    /// Sent when an event does not fit the queue: the watcher then ends
    /// this subscription as if its reader went, and the stream of the
    /// connection (`bastion_net::conn`) subscribes again and gives the
    /// device the truth in a new reset (14.3 rule 5).
    kick: Option<oneshot::Sender<()>>,
}

impl Subscriber {
    /// Sends one event. A full or closed queue ends the subscription, so
    /// no event is lost while it lives.
    fn deliver(&mut self, device_id: &str, event: pb::device_event::Event) {
        if let Err(error) = self.events.try_send(event) {
            tracing::warn!(%error, device = %device_id, "a device event was not sent, the subscription ends");
            if let Some(kick) = self.kick.take() {
                // A watcher that is gone has ended the subscription already.
                let _ = kick.send(());
            }
        }
    }
}

/// How a request that waits ends, for its `device_run`.
enum Answer {
    /// The device answered (14.7).
    Decided(DeviceDecision, Option<pb::DeviceRunResult>),
    /// The device turned the tool off (14.2 rule 4).
    Off,
}

/// One request that waits for its device.
struct Waiting {
    device_id: String,
    request: pb::DeviceRunRequest,
    /// Who takes the entry out of the map decides: the answer, the
    /// unregister, the time limit or the end of the call.
    answer: oneshot::Sender<Answer>,
}

/// The devices that hold a `device` stream, and the requests that wait.
pub(crate) struct DeviceTools {
    /// The subscriptions of each device ID. A device with one or more is `connected`.
    streams: Mutex<HashMap<String, Vec<Subscriber>>>,
    next_id: AtomicU64,
    /// The requests that wait, by request ID. Locked after `streams` when both are.
    requests: Mutex<HashMap<String, Waiting>>,
}

impl DeviceTools {
    pub(crate) fn new() -> DeviceTools {
        DeviceTools {
            streams: Mutex::new(HashMap::new()),
            next_id: AtomicU64::new(1),
            requests: Mutex::new(HashMap::new()),
        }
    }

    fn requests(&self) -> std::sync::MutexGuard<'_, HashMap<String, Waiting>> {
        // A poisoned lock only means that a thread panicked while it held
        // it; the map is still whole.
        lock(&self.requests)
    }

    /// The requests of a device that wait, oldest first.
    fn pending(&self, device_id: &str) -> Vec<pb::DeviceRunRequest> {
        let mut pending: Vec<pb::DeviceRunRequest> = self
            .requests()
            .values()
            .filter(|waiting| waiting.device_id == device_id)
            .map(|waiting| waiting.request.clone())
            .collect();
        pending.sort_by_key(|request| request.expires_ms.saturating_sub(u64::from(request.timeout_s) * 1000));
        pending
    }

    /// Sends one event to every subscription of a device. A full or closed
    /// queue ends its subscription: the reset of the next subscribe says the truth.
    fn send(&self, device_id: &str, event: pb::device_event::Event) {
        let mut streams = match self.streams.lock() {
            Ok(streams) => streams,
            Err(_) => return tracing::error!(device = %device_id, "a device event was not sent: the lock of the streams is poisoned"),
        };
        for sub in streams.get_mut(device_id).into_iter().flatten() {
            sub.deliver(device_id, event.clone());
        }
    }

    /// The host stops waiting for a request: it goes, and the device gets `cancelled`.
    /// False: something else took it first.
    fn cancel(&self, request_id: &str) -> bool {
        let Some(waiting) = self.requests().remove(request_id) else {
            return false;
        };
        self.send(&waiting.device_id, pb::device_event::Event::Cancelled(request_id.to_string()));
        true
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
            // The store's NOCASE folds A-Z only; `device_run` finds a device
            // with full case folding, so two names must differ by it too.
            let folded = register.name.to_lowercase();
            if rows
                .iter()
                .any(|row| row.device_id != device_id && row.name.to_lowercase() == folded)
            {
                return Err(StoreError::Exists(format!("a device named {}", register.name)));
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
        // Every request of the device that waits ends (14.2 rule 4).
        let ended: Vec<Waiting> = {
            let mut requests = self.inner.devices.requests();
            let ids: Vec<String> = requests
                .iter()
                .filter(|(_, waiting)| waiting.device_id == device_id)
                .map(|(id, _)| id.clone())
                .collect();
            ids.iter().filter_map(|id| requests.remove(id)).collect()
        };
        for waiting in ended {
            let _ = waiting.answer.send(Answer::Off);
        }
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
        let (kick, kicked) = oneshot::channel();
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
                kick: Some(kick),
            });
            let list = devices_now(s, &streams, Some(memory))?;
            // Under the lock of the streams: a request made now is either
            // in the reset or sent on this subscription.
            Ok(Some((list, self.inner.devices.pending(device_id))))
        })?;
        let Some((list, pending)) = found else {
            return Err(EngineError::new(
                ErrorCode::FailedPrecondition,
                "this device did not turn the device tool on",
            ));
        };
        self.publish_device(device_id, list);
        tokio::spawn(watch_end(
            Arc::downgrade(&self.inner),
            device_id.to_string(),
            id,
            watcher,
            stopped,
            kicked,
        ));
        Ok(DeviceSubscription {
            reset: pb::DeviceReset { pending },
            events: receiver,
        })
    }

    /// E415a. The devices for `HostSnapshot.devices`, by name with no case.
    pub(crate) async fn device_snapshot(&self) -> Result<Vec<pb::DeviceTool>, EngineError> {
        self.store(|s| devices_now(s, &*self.inner.devices.streams()?, None))
    }

    /// E415a. A device whose token was revoked, or is not in the devices
    /// file (`DeviceStore` of `bastion_net`, at `paths.devices_file()`), loses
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
        if caller.local {
            return Err(EngineError::new(
                ErrorCode::FailedPrecondition,
                "the device tool is only for a device over the tailnet",
            ));
        }
        let decision = check_answer(&answer)?;
        let waiting = {
            let mut requests = self.inner.devices.requests();
            // Nothing of the answer names the device: the connection does.
            match requests.get(&answer.request_id) {
                Some(waiting) if waiting.device_id == caller.device_id => requests.remove(&answer.request_id),
                _ => None,
            }
        };
        if let Some(waiting) = waiting {
            // The call may have ended in between: then nobody reads it.
            let _ = waiting.answer.send(Answer::Decided(decision, answer.result));
        }
        Ok(())
    }

    /// E415b. One call of `device_run` of `chat` (14.3), with the result
    /// texts of 14.7. `None`: the call ended by one of the ways of 5.3 (the
    /// device gets the event `cancelled`, and no reply is written). The log
    /// holds the length of the command, never the command or the output.
    pub(crate) async fn device_run(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let refused = |text: String| Some(CallOutcome::Text { text, is_error: true });
        let asked = match Asked::of(&arguments) {
            Ok(asked) => asked,
            Err(text) => return refused(text),
        };
        let devices = match self.store(|s| s.device_tools()) {
            Ok(devices) => devices,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "device_run: the devices cannot be read");
                return refused("Bastion could not read its devices. The command did not run.".to_string());
            }
        };
        let wanted = asked.device.to_lowercase();
        let Some(row) = devices.iter().find(|row| row.name.to_lowercase() == wanted) else {
            let names: Vec<&str> = devices.iter().map(|row| row.name.as_str()).collect();
            return refused(format!("No device named {}. Devices: {}.", asked.device, names.join(", ")));
        };
        let name = row.name.clone();
        let workspace_name = self.workspace(&chat.workspace_id).map(|w| w.name).unwrap_or_default();
        let agent_name = self.agent_name(chat).await;
        let waits = &self.inner.waits;
        let timeout = Duration::from_secs(u64::from(asked.timeout_s));
        let wait = waits.device_approval + timeout + waits.device_reply_margin;
        let request = pb::DeviceRunRequest {
            request_id: new_id(),
            command: asked.command,
            cwd: asked.cwd,
            timeout_s: asked.timeout_s,
            chat_title: chat.title.clone(),
            workspace_name,
            agent_name,
            expires_ms: now_ms() + wait.as_millis() as u64,
        };
        let request_id = request.request_id.clone();
        let command_bytes = request.command.len();
        let (answer, answered) = oneshot::channel();
        // The streams are locked over the insert and the send: a subscribe
        // gets the request in its reset or as an event, never both or none.
        {
            let Ok(mut streams) = self.inner.devices.streams.lock() else {
                tracing::error!(chat = %chat.chat_id, "device_run: the lock of the device streams is poisoned");
                return refused("Bastion could not reach its devices. The command did not run.".to_string());
            };
            if !DeviceTools::is_connected(&streams, &row.device_id) {
                return refused(format!("{name} is not connected now. It must be awake, with Bastion open."));
            }
            let mut requests = self.inner.devices.requests();
            if requests.values().filter(|waiting| waiting.device_id == row.device_id).count() >= DEVICE_PENDING_MAX {
                return refused(format!("{name} has too many commands that wait."));
            }
            requests.insert(
                request_id.clone(),
                Waiting {
                    device_id: row.device_id.clone(),
                    request: request.clone(),
                    answer,
                },
            );
            drop(requests);
            for sub in streams.get_mut(&row.device_id).into_iter().flatten() {
                sub.deliver(&row.device_id, pb::device_event::Event::Request(request.clone()));
            }
        }
        let started = Instant::now();
        tracing::info!(device = %name, chat = %chat.chat_id, command_bytes, "device_run: a request waits for the device");
        let outcome = match wait_answer(
            &self.inner.devices,
            &request_id,
            answered,
            tokio::time::Instant::now() + wait,
            guard.ended(),
        )
        .await
        {
            Waited::Answer(outcome) => outcome,
            Waited::Expired => {
                tracing::info!(device = %name, chat = %chat.chat_id, "device_run: the device did not answer");
                return refused(format!("{name} did not answer."));
            }
            Waited::Ended => {
                tracing::info!(device = %name, chat = %chat.chat_id, "device_run: the call ended before an answer");
                return None;
            }
        };
        let elapsed_ms = started.elapsed().as_millis() as u64;
        match outcome {
            Some(Answer::Decided(decision, result)) => {
                let exit_code = result.as_ref().and_then(|result| result.exit_code);
                tracing::info!(device = %name, chat = %chat.chat_id, ?decision, ?exit_code, elapsed_ms, "device_run: the device answered");
                Some(result_text(
                    &name,
                    decision,
                    result.as_ref(),
                    asked.timeout_s,
                    waits.device_approval,
                ))
            }
            Some(Answer::Off) => refused(format!("{name} turned the device tool off.")),
            // The sender went with no answer: only an end of the engine does that.
            None => None,
        }
    }

    /// The name of the agent entry of a chat, for the card.
    async fn agent_name(&self, chat: &pb::Chat) -> String {
        let facts = ChatFacts {
            chat_id: chat.chat_id.clone(),
            organization_id: String::new(),
            workspace_id: chat.workspace_id.clone(),
            family: None,
            nested: false,
        };
        let agents = match self.tool_memory().await {
            Ok(memory) => memory.input_for(&facts).agents,
            Err(error) => {
                tracing::warn!(%error, "device_run: the agents are not known");
                Vec::new()
            }
        };
        agents
            .into_iter()
            .find(|(id, _)| *id == chat.agent)
            .map_or_else(|| chat.agent.clone(), |(_, name)| name)
    }
}

/// How the wait for a device's answer ended.
enum Waited {
    /// The answer, or `None` when its sender went with no answer.
    Answer(Option<Answer>),
    /// The time limit came first.
    Expired,
    /// The call ended (5.3).
    Ended,
}

/// Waits for the answer of `request_id`, the time limit or the end of the
/// call. The end of the call is looked at first, so nothing runs after it;
/// an answer that is there already wins over the time limit.
async fn wait_answer(
    devices: &DeviceTools,
    request_id: &str,
    mut answered: oneshot::Receiver<Answer>,
    deadline: tokio::time::Instant,
    ended: impl std::future::Future<Output = ()>,
) -> Waited {
    tokio::select! {
        biased;
        () = ended => {
            devices.cancel(request_id);
            Waited::Ended
        }
        answer = &mut answered => Waited::Answer(answer.ok()),
        () = tokio::time::sleep_until(deadline) => {
            if devices.cancel(request_id) {
                return Waited::Expired;
            }
            // `answer_device_run` took the entry in between: its answer is
            // on its way, and it wins.
            Waited::Answer(answered.await.ok())
        }
    }
}

/// The arguments of a call of `device_run` that the host checks (14.3 rule 1).
struct Asked {
    device: String,
    command: String,
    cwd: String,
    timeout_s: u32,
}

impl Asked {
    /// The text of the rule that failed, for the agent. The command and
    /// the folder go as they are: only the device can judge them.
    fn of(arguments: &Value) -> Result<Asked, String> {
        let text = |key: &str| arguments.get(key).and_then(Value::as_str);
        let (Some(device), Some(command)) = (text("device"), text("command")) else {
            return Err("device_run needs a device and a command, as text.".to_string());
        };
        if command.is_empty() || command.len() > DEVICE_COMMAND_MAX_BYTES {
            return Err(format!("The command must be 1 to {DEVICE_COMMAND_MAX_BYTES} bytes."));
        }
        if command.contains('\0') {
            return Err("The command holds a NUL.".to_string());
        }
        let cwd = match arguments.get("cwd") {
            None | Some(Value::Null) => "",
            Some(Value::String(cwd)) => cwd.as_str(),
            Some(_) => return Err("The folder must be text.".to_string()),
        };
        if cwd.len() > DEVICE_CWD_MAX_BYTES {
            return Err(format!("The folder is longer than {DEVICE_CWD_MAX_BYTES} bytes."));
        }
        if cwd.contains('\0') {
            return Err("The folder holds a NUL.".to_string());
        }
        let max = DEVICE_RUN_MAX_TIMEOUT.as_secs();
        let timeout_s = match arguments.get("timeout") {
            None | Some(Value::Null) => DEVICE_RUN_DEFAULT_TIMEOUT.as_secs(),
            Some(value) => match value.as_u64() {
                Some(seconds) if (1..=max).contains(&seconds) => seconds,
                _ => return Err(format!("The time limit must be 1 to {max} seconds.")),
            },
        };
        Ok(Asked {
            device: device.to_string(),
            command: command.to_string(),
            cwd: cwd.to_string(),
            timeout_s: u32::try_from(timeout_s).map_err(|_| format!("The time limit must be 1 to {max} seconds."))?,
        })
    }
}

/// The checks of an answer (section 2, the row `answer_device_run`).
fn check_answer(answer: &pb::AnswerDeviceRun) -> Result<DeviceDecision, EngineError> {
    let decision = DeviceDecision::try_from(answer.decision).unwrap_or(DeviceDecision::Unspecified);
    let result = answer.result.as_ref();
    match decision {
        DeviceDecision::Unspecified => return Err(EngineError::invalid("a device decision is needed")),
        DeviceDecision::Failed if result.is_none_or(|result| result.error.is_empty()) => {
            return Err(EngineError::invalid("FAILED needs result.error"));
        }
        DeviceDecision::RunOnce | DeviceDecision::Always | DeviceDecision::AllowedByList if result.is_none() => {
            return Err(EngineError::invalid("a command that ran needs its result"));
        }
        _ => {}
    }
    if result.is_some_and(|result| result.output.len() > DEVICE_OUTPUT_MAX_BYTES) {
        return Err(EngineError::invalid(format!(
            "the output of a device command is at most {DEVICE_OUTPUT_MAX_BYTES} bytes"
        )));
    }
    Ok(decision)
}

/// What the agent gets for an answer of the device (14.7).
fn result_text(
    name: &str,
    decision: DeviceDecision,
    result: Option<&pb::DeviceRunResult>,
    timeout_s: u32,
    approval: Duration,
) -> CallOutcome {
    let error = |text: String| CallOutcome::Text { text, is_error: true };
    match (decision, result) {
        (DeviceDecision::RunOnce | DeviceDecision::Always | DeviceDecision::AllowedByList, Some(result)) => {
            let mut text = if result.timed_out {
                format!("stopped after the time limit of {timeout_s} seconds")
            } else if let Some(code) = result.exit_code {
                format!("exit code {code}")
            } else {
                format!("stopped by {}", result.signal)
            };
            text.push('\n');
            text.push_str(&result.output);
            if result.output_cut {
                if !text.ends_with('\n') {
                    text.push('\n');
                }
                text.push_str(&format!("[output cut at {DEVICE_OUTPUT_MAX_BYTES} bytes]"));
            }
            CallOutcome::Text { text, is_error: false }
        }
        (DeviceDecision::Deny, _) => error(format!("The owner denied this command on {name}.")),
        (DeviceDecision::NoAnswer, _) => error(format!(
            "Nobody answered on {name} in {} minutes. The command did not run.",
            approval.as_secs().div_ceil(60)
        )),
        (DeviceDecision::Failed, result) => error(format!(
            "{name} could not run the command: {}",
            result.map(|result| result.error.as_str()).unwrap_or_default()
        )),
        // `check_answer` let no other pair through.
        _ => error(format!("{name} gave an answer that Bastion does not know.")),
    }
}

/// Waits for the end of one subscription: the receiver dropped
/// (`Sender::closed`), an event did not fit its queue (`kicked`), or
/// `unregister_device` dropped its stop. At the first two,
/// the last subscription of a device writes `seen_ms` and sends
/// `device_upserted` with `connected` false. It holds the engine weakly, so
/// a live stream does not keep a stopped engine.
async fn watch_end(
    engine: std::sync::Weak<crate::engine::Inner>,
    device_id: String,
    id: u64,
    sender: mpsc::Sender<pb::device_event::Event>,
    stopped: oneshot::Receiver<()>,
    kicked: oneshot::Receiver<()>,
) {
    tokio::select! {
        () = sender.closed() => {}
        Ok(()) = kicked => {}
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
            peer_pid: None,
        }
    }

    #[test]
    fn e415a_only_a_device_over_the_tailnet() {
        let id = bastion_protocol::ids::new_id();
        assert!(check_caller(&caller(&id, false)).is_ok());
        for refused in [caller(&id, true), caller("", false), caller(CLI_DEVICE_ID, false)] {
            let error = check_caller(&refused).expect_err("refused");
            assert_eq!(error.code, ErrorCode::FailedPrecondition, "{refused:?}");
        }
    }

    #[test]
    fn e415b_a_timeout_that_is_no_whole_number_is_refused() {
        for timeout in [serde_json::json!(1.5), serde_json::json!("7"), serde_json::json!(-1)] {
            let arguments = serde_json::json!({ "device": "a", "command": "date", "timeout": timeout });
            assert!(Asked::of(&arguments).is_err(), "{timeout}");
        }
        let asked = Asked::of(&serde_json::json!({ "device": "a", "command": " date ", "cwd": null })).expect("asked");
        assert_eq!((asked.command.as_str(), asked.cwd.as_str()), (" date ", ""));
    }

    #[test]
    fn e415b_output_cut_starts_a_line_of_its_own() {
        let result = pb::DeviceRunResult {
            exit_code: Some(0),
            output: "no end".to_string(),
            output_cut: true,
            ..Default::default()
        };
        let CallOutcome::Text { text, is_error } = result_text("a", DeviceDecision::RunOnce, Some(&result), 60, Duration::from_secs(300))
        else {
            panic!("not a text");
        };
        assert!(!is_error);
        assert_eq!(
            text,
            format!("exit code 0\nno end\n[output cut at {DEVICE_OUTPUT_MAX_BYTES} bytes]")
        );
    }

    /// Code check 2, finding 2: the answer and the time limit are ready in
    /// the same poll. The answer was taken by `answer_device_run`, so it
    /// must win; the old `select!` picked a branch at random and then gave
    /// no reply.
    #[tokio::test]
    async fn e415b_an_answer_ready_with_the_time_limit_wins() {
        let devices = DeviceTools::new();
        let past = tokio::time::Instant::now();
        // The timer of the runtime moves past `past`, so a sleep until it
        // is ready at its first poll.
        tokio::time::sleep(Duration::from_millis(20)).await;
        for _ in 0..64 {
            let (answer, answered) = oneshot::channel();
            let request_id = new_id();
            devices.requests().insert(
                request_id.clone(),
                Waiting {
                    device_id: "d".to_string(),
                    request: pb::DeviceRunRequest::default(),
                    answer,
                },
            );
            // What `answer_device_run` does.
            let Some(waiting) = devices.requests().remove(&request_id) else {
                panic!("the request waits");
            };
            assert!(waiting.answer.send(Answer::Decided(DeviceDecision::Deny, None)).is_ok());
            let waited = wait_answer(&devices, &request_id, answered, past, std::future::pending()).await;
            assert!(matches!(waited, Waited::Answer(Some(Answer::Decided(DeviceDecision::Deny, None)))));
        }
    }

    /// The end of the call wins over an answer that is there already
    /// (code check 2, finding 11).
    #[tokio::test]
    async fn e415b_an_ended_call_wins_over_an_answer() {
        let devices = DeviceTools::new();
        for _ in 0..64 {
            let (answer, answered) = oneshot::channel();
            assert!(answer.send(Answer::Off).is_ok());
            let waited = wait_answer(
                &devices,
                "r",
                answered,
                tokio::time::Instant::now() + Duration::from_secs(60),
                std::future::ready(()),
            )
            .await;
            assert!(matches!(waited, Waited::Ended));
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
