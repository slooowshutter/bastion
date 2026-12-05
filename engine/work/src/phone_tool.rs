//! Part 26 (CONTRACTS-26.md): Phone Bridge on the host.
//!
//! Paired iPhones register via `register_phone`, subscribe to the `phone`
//! stream (`watch_phone`), and answer live `PhoneQueryRequest` frames with
//! `answer_phone_query`. Agents on the Mac invoke the `phone` hub tool.
//!
//! Caller identity always comes from `Caller.device_id`. The local socket and
//! `cli` are refused. Logs hold only source, action, status and timings—never
//! personal data or photo bytes.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use bastion_agent::hub::{CallOutcome, PhoneSummary};
use bastion_core::EngineError;
use bastion_core::limits::{
    PHONE_CAPABILITIES_MAX, PHONE_IMAGE_MAX_BYTES, PHONE_NAME_MAX, PHONE_PARAMS_MAX_BYTES, PHONE_PENDING_MAX, PHONE_QUERY_DEFAULT_TIMEOUT,
    PHONE_QUERY_MAX_TIMEOUT, PHONE_RESULT_MAX_BYTES, PHONES_MAX,
};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::host_event::Event;
use bastion_store::{PhoneBridgeRow, Store, StoreError};
use bastion_term::registry::{Caller, PhoneSubscription};
use serde_json::{Value, json};
use tokio::sync::{mpsc, oneshot};

use crate::chats::hub_calls::CallGuard;
use crate::engine::{Engine, now_ms};
use crate::helpers::lock;

const PHONE_EVENTS_QUEUE: usize = PHONE_PENDING_MAX * 2;

/// Known lowercase iOS source names accepted in `register_phone` and `phone` calls.
pub const PHONE_SOURCES: &[&str] = &[
    "reminders",
    "calendar",
    "health",
    "photos",
    "contacts",
    "home",
    "motion",
    "location",
    "music",
    "focus",
];

struct Subscriber {
    id: u64,
    events: mpsc::Sender<pb::phone_event::Event>,
    _stop: oneshot::Sender<()>,
    kick: Option<oneshot::Sender<()>>,
}

impl Subscriber {
    fn deliver(&mut self, device_id: &str, event: pb::phone_event::Event) {
        if let Err(error) = self.events.try_send(event) {
            tracing::warn!(%error, device = %device_id, "a phone event was not sent, the subscription ends");
            if let Some(kick) = self.kick.take() {
                let _ = kick.send(());
            }
        }
    }
}

enum Answer {
    Result(pb::PhoneQueryResult),
    Off,
}

struct Waiting {
    device_id: String,
    request: pb::PhoneQueryRequest,
    answer: oneshot::Sender<Answer>,
}

/// Active `phone` stream subscriptions and pending requests.
pub(crate) struct PhoneTools {
    streams: Mutex<HashMap<String, Vec<Subscriber>>>,
    next_id: AtomicU64,
    requests: Mutex<HashMap<String, Waiting>>,
}

impl PhoneTools {
    pub(crate) fn new() -> PhoneTools {
        PhoneTools {
            streams: Mutex::new(HashMap::new()),
            next_id: AtomicU64::new(1),
            requests: Mutex::new(HashMap::new()),
        }
    }

    fn requests(&self) -> std::sync::MutexGuard<'_, HashMap<String, Waiting>> {
        lock(&self.requests)
    }

    fn streams(&self) -> Result<std::sync::MutexGuard<'_, HashMap<String, Vec<Subscriber>>>, StoreError> {
        self.streams
            .lock()
            .map_err(|_| StoreError::Corrupt("the lock of the phone streams is poisoned".into()))
    }

    fn is_connected(streams: &HashMap<String, Vec<Subscriber>>, device_id: &str) -> bool {
        streams.get(device_id).is_some_and(|subs| !subs.is_empty())
    }

    fn pending(&self, device_id: &str) -> Vec<pb::PhoneQueryRequest> {
        let mut pending: Vec<pb::PhoneQueryRequest> = self
            .requests()
            .values()
            .filter(|waiting| waiting.device_id == device_id)
            .map(|waiting| waiting.request.clone())
            .collect();
        pending.sort_by_key(|request| request.expires_ms.saturating_sub(u64::from(request.timeout_s) * 1000));
        pending
    }

    fn send(&self, device_id: &str, event: pb::phone_event::Event) {
        let mut streams = match self.streams.lock() {
            Ok(streams) => streams,
            Err(_) => {
                tracing::error!(device = %device_id, "a phone event was not sent: streams lock poisoned");
                return;
            }
        };
        for sub in streams.get_mut(device_id).into_iter().flatten() {
            sub.deliver(device_id, event.clone());
        }
    }

    fn cancel(&self, request_id: &str) -> bool {
        let Some(waiting) = self.requests().remove(request_id) else {
            return false;
        };
        self.send(&waiting.device_id, pb::phone_event::Event::Cancelled(request_id.to_string()));
        true
    }
}

fn check_caller(caller: &Caller) -> Result<(), EngineError> {
    if caller.local || caller.device_id.is_empty() || caller.device_id == CLI_DEVICE_ID {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "Phone Bridge is only for a paired phone over the network",
        ));
    }
    Ok(())
}

fn check_name(name: &str) -> Result<(), EngineError> {
    let count = name.chars().count();
    if count == 0 || count > PHONE_NAME_MAX {
        return Err(EngineError::invalid(format!("a phone name has 1 to {PHONE_NAME_MAX} characters")));
    }
    if name.chars().any(char::is_control) {
        return Err(EngineError::invalid("a phone name has no control character"));
    }
    Ok(())
}

fn check_capabilities(raw: &[String]) -> Result<Vec<String>, EngineError> {
    if raw.len() > PHONE_CAPABILITIES_MAX {
        return Err(EngineError::invalid(format!("at most {PHONE_CAPABILITIES_MAX} phone capabilities")));
    }
    let mut cleaned: Vec<String> = Vec::with_capacity(raw.len());
    for cap in raw {
        let normalized = cap.trim().to_ascii_lowercase();
        if normalized.is_empty() || normalized.len() > 40 || !normalized.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
        {
            return Err(EngineError::invalid(format!("invalid phone capability: {cap}")));
        }
        if !cleaned.contains(&normalized) {
            cleaned.push(normalized);
        }
    }
    Ok(cleaned)
}

fn phone_pb(row: &PhoneBridgeRow, connected: bool) -> pb::PhoneBridge {
    pb::PhoneBridge {
        device_id: row.device_id.clone(),
        name: row.name.clone(),
        connected,
        capabilities: row.capabilities.clone(),
        paired_ms: row.paired_ms,
        seen_ms: row.seen_ms,
    }
}

fn phones_now(store: &Store, streams: &HashMap<String, Vec<Subscriber>>) -> Result<Vec<pb::PhoneBridge>, StoreError> {
    Ok(store
        .phone_bridges()?
        .iter()
        .map(|row| phone_pb(row, PhoneTools::is_connected(streams, &row.device_id)))
        .collect())
}

impl Engine {
    /// Registers or updates a paired iPhone's Phone Bridge entry.
    pub(crate) async fn register_phone(&self, caller: &Caller, register: pb::RegisterPhone) -> Result<pb::PhoneBridge, EngineError> {
        check_caller(caller)?;
        check_name(&register.name)?;
        let capabilities = check_capabilities(&register.capabilities)?;
        let device_id = caller.device_id.as_str();
        let (phone, list, changed) = self.store(|s| {
            let rows = s.phone_bridges()?;
            let existing = rows.iter().find(|row| row.device_id == device_id);
            if existing.is_none() && rows.len() >= PHONES_MAX {
                return Err(StoreError::Full(format!("at most {PHONES_MAX} phones on a host")));
            }
            let folded = register.name.to_lowercase();
            if rows
                .iter()
                .any(|row| row.device_id != device_id && row.name.to_lowercase() == folded)
            {
                return Err(StoreError::Exists(format!("a phone named {}", register.name)));
            }
            let row = PhoneBridgeRow {
                device_id: device_id.to_string(),
                name: register.name.clone(),
                capabilities,
                paired_ms: existing.map_or_else(now_ms, |row| row.paired_ms),
                seen_ms: existing.map_or(0, |row| row.seen_ms),
            };
            let caps_or_name_changed = existing.is_none_or(|old| old.name != row.name || old.capabilities != row.capabilities);
            s.upsert_phone_bridge(&row)?;
            let streams = self.inner.phones.streams()?;
            let list = phones_now(s, &streams)?;
            let phone = phone_pb(&row, PhoneTools::is_connected(&streams, device_id));
            Ok((phone, list, caps_or_name_changed))
        })?;
        let event = phone.clone();
        self.registry().publish(|snapshot| {
            snapshot.phones = list.clone();
            Some(Event::PhoneUpserted(event.clone()))
        });
        if changed {
            self.tools_changed("", "");
        }
        Ok(phone)
    }

    /// Removes the caller's Phone Bridge registration and cancels waiting requests.
    pub(crate) async fn unregister_phone(&self, caller: &Caller) -> Result<(), EngineError> {
        check_caller(caller)?;
        let device_id = caller.device_id.as_str();
        let removed = self.store(|s| {
            let removed = s.remove_phone_bridge(device_id)?;
            let mut streams = self.inner.phones.streams()?;
            streams.remove(device_id);
            let list = phones_now(s, &streams)?;
            Ok(removed.then_some(list))
        })?;
        let ended: Vec<Waiting> = {
            let mut requests = self.inner.phones.requests();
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
        let Some(list) = removed else { return Ok(()) };
        let id = device_id.to_string();
        self.registry().publish(|snapshot| {
            snapshot.phones = list.clone();
            Some(Event::PhoneRemoved(pb::Removed { id: id.clone() }))
        });
        self.tools_changed("", "");
        Ok(())
    }

    /// Subscribes a registered iPhone to its `phone` stream.
    pub(crate) async fn watch_phone(&self, caller: &Caller) -> Result<PhoneSubscription, EngineError> {
        check_caller(caller)?;
        let device_id = caller.device_id.as_str();
        let (sender, receiver) = mpsc::channel(PHONE_EVENTS_QUEUE);
        let (stop, stopped) = oneshot::channel();
        let (kick, kicked) = oneshot::channel();
        let id = self.inner.phones.next_id.fetch_add(1, Ordering::Relaxed);
        let watcher = sender.clone();
        let found = self.store(|s| {
            if !s.phone_bridges()?.iter().any(|row| row.device_id == device_id) {
                return Ok(None);
            }
            s.set_phone_seen(device_id, now_ms())?;
            let mut streams = self.inner.phones.streams()?;
            streams.entry(device_id.to_string()).or_default().push(Subscriber {
                id,
                events: sender,
                _stop: stop,
                kick: Some(kick),
            });
            let list = phones_now(s, &streams)?;
            Ok(Some((list, self.inner.phones.pending(device_id))))
        })?;
        let Some((list, pending)) = found else {
            return Err(EngineError::new(
                ErrorCode::FailedPrecondition,
                "this phone did not turn Phone Bridge on",
            ));
        };
        self.publish_phone(device_id, list);
        tokio::spawn(watch_phone_end(
            Arc::downgrade(&self.inner),
            device_id.to_string(),
            id,
            watcher,
            stopped,
            kicked,
        ));
        Ok(PhoneSubscription {
            reset: pb::PhoneReset { pending },
            events: receiver,
        })
    }

    /// Snapshot list of registered phones for `HostSnapshot.phones`.
    pub(crate) async fn phone_snapshot(&self) -> Result<Vec<pb::PhoneBridge>, EngineError> {
        self.store(|s| phones_now(s, &*self.inner.phones.streams()?))
    }

    /// Live summary of registered phones for MCP hub tool advertisement.
    pub(crate) fn phone_summaries(&self) -> Vec<PhoneSummary> {
        match self.store(|s| phones_now(s, &*self.inner.phones.streams()?)) {
            Ok(list) => list
                .into_iter()
                .map(|p| PhoneSummary {
                    name: p.name,
                    connected: p.connected,
                    capabilities: p.capabilities,
                })
                .collect(),
            Err(error) => {
                tracing::warn!(%error, "phone_summaries: could not read phone_bridge rows");
                Vec::new()
            }
        }
    }

    /// Removes Phone Bridge entries for devices revoked or missing from `devices.json`.
    pub(crate) async fn forget_revoked_phones(&self) {
        let rows = match self.store(|s| s.phone_bridges()) {
            Ok(rows) if rows.is_empty() => return,
            Ok(rows) => rows,
            Err(error) => {
                tracing::error!(%error, "the phones of Phone Bridge cannot be read");
                return;
            }
        };
        let file = self.paths().devices_file();
        let ids: Vec<String> = rows.into_iter().map(|row| row.device_id).collect();
        let revoked = tokio::task::spawn_blocking(move || {
            let devices = DeviceStore::open(&file)?;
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
                tracing::error!(%error, "the devices file cannot be read, no phone row is removed");
                return;
            }
            Err(error) => {
                tracing::error!(%error, "the read of the devices file failed, no phone row is removed");
                return;
            }
        };
        for device_id in revoked {
            match self.store(|s| s.remove_phone_bridge(&device_id)) {
                Ok(_) => tracing::info!(device = %device_id, "a revoked or unknown phone lost its Phone Bridge row"),
                Err(error) => tracing::error!(%error, device = %device_id, "could not remove revoked phone row"),
            }
        }
    }

    fn publish_phone(&self, device_id: &str, list: Vec<pb::PhoneBridge>) {
        let Some(phone) = list.iter().find(|p| p.device_id == device_id).cloned() else {
            return;
        };
        self.registry().publish(|snapshot| {
            snapshot.phones = list.clone();
            Some(Event::PhoneUpserted(phone.clone()))
        });
    }

    /// Receives the iPhone's answer to a pending `PhoneQueryRequest`.
    pub(crate) async fn answer_phone_query(&self, caller: &Caller, answer: pb::AnswerPhoneQuery) -> Result<(), EngineError> {
        check_caller(caller)?;
        let result = check_phone_answer(&answer)?;
        let waiting = {
            let mut requests = self.inner.phones.requests();
            match requests.get(&answer.request_id) {
                Some(waiting) if waiting.device_id == caller.device_id => requests.remove(&answer.request_id),
                _ => None,
            }
        };
        if let Some(waiting) = waiting {
            let _ = waiting.answer.send(Answer::Result(result));
        }
        Ok(())
    }

    /// Executes one MCP `phone` tool call from a chat agent.
    pub(crate) async fn call_phone(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let refused = |text: String| Some(CallOutcome::Text { text, is_error: true });
        let asked = match AskedPhone::of(&arguments) {
            Ok(asked) => asked,
            Err(text) => return refused(text),
        };
        let phones = match self.store(|s| phones_now(s, &*self.inner.phones.streams()?)) {
            Ok(phones) => phones,
            Err(error) => {
                tracing::error!(%error, chat = %chat.chat_id, "phone: could not read registered phones");
                return refused("Bastion could not read its registered phones.".to_string());
            }
        };
        if asked.source == "capabilities" {
            let payload = json!({
                "phones": phones.iter().map(|p| json!({
                    "name": p.name,
                    "connected": p.connected,
                    "capabilities": p.capabilities,
                    "seen_ms": p.seen_ms,
                })).collect::<Vec<_>>(),
                "supported_sources": PHONE_SOURCES,
            });
            return Some(CallOutcome::Text {
                text: payload.to_string(),
                is_error: false,
            });
        }
        let target = match pick_phone(&phones, asked.phone.as_deref()) {
            Ok(target) => target,
            Err(text) => return refused(text),
        };
        let name = target.name.clone();
        if !target.capabilities.iter().any(|c| c == &asked.source) {
            let enabled = if target.capabilities.is_empty() {
                "none".to_string()
            } else {
                target.capabilities.join(", ")
            };
            return refused(format!(
                "{name} does not have '{}' enabled in Phone Bridge. Enabled apps: {enabled}.",
                asked.source
            ));
        }
        let workspace_name = self.workspace(&chat.workspace_id).map(|w| w.name).unwrap_or_default();
        let agent_name = self.phone_agent_name(chat).await;
        let timeout = Duration::from_secs(u64::from(asked.timeout_s));
        let wait = timeout + self.inner.waits.device_reply_margin;
        let request = pb::PhoneQueryRequest {
            request_id: new_id(),
            source: asked.source.clone(),
            action: asked.action.clone(),
            params_json: asked.params_json,
            timeout_s: asked.timeout_s,
            chat_title: chat.title.clone(),
            workspace_name,
            agent_name,
            expires_ms: now_ms() + wait.as_millis() as u64,
        };
        let request_id = request.request_id.clone();
        let (answer, answered) = oneshot::channel();
        {
            let Ok(mut streams) = self.inner.phones.streams.lock() else {
                tracing::error!(chat = %chat.chat_id, "phone: streams lock poisoned");
                return refused("Bastion could not reach Phone Bridge.".to_string());
            };
            if !PhoneTools::is_connected(&streams, &target.device_id) {
                return refused(format!(
                    "{name} is not connected right now. Open Bastion on your iPhone with Phone Bridge enabled and try again."
                ));
            }
            let mut requests = self.inner.phones.requests();
            if requests.values().filter(|waiting| waiting.device_id == target.device_id).count() >= PHONE_PENDING_MAX {
                return refused(format!("{name} has too many phone requests in flight."));
            }
            requests.insert(
                request_id.clone(),
                Waiting {
                    device_id: target.device_id.clone(),
                    request: request.clone(),
                    answer,
                },
            );
            drop(requests);
            for sub in streams.get_mut(&target.device_id).into_iter().flatten() {
                sub.deliver(&target.device_id, pb::phone_event::Event::Request(request.clone()));
            }
        }
        let started = Instant::now();
        tracing::info!(
            phone = %name,
            chat = %chat.chat_id,
            source = %asked.source,
            action = %asked.action,
            "phone: request sent to iPhone"
        );
        let outcome = match wait_phone_answer(
            &self.inner.phones,
            &request_id,
            answered,
            tokio::time::Instant::now() + wait,
            guard.ended(),
        )
        .await
        {
            Waited::Answer(outcome) => outcome,
            Waited::Expired => {
                tracing::info!(phone = %name, source = %asked.source, action = %asked.action, "phone: timed out");
                return refused(format!(
                    "{name} did not answer within {}s. Make sure Bastion is open on your iPhone.",
                    asked.timeout_s
                ));
            }
            Waited::Ended => {
                tracing::info!(phone = %name, source = %asked.source, action = %asked.action, "phone: call ended before answer");
                return None;
            }
        };
        let elapsed_ms = started.elapsed().as_millis() as u64;
        match outcome {
            Some(Answer::Result(result)) => {
                tracing::info!(
                    phone = %name,
                    source = %asked.source,
                    action = %asked.action,
                    ok = result.ok,
                    image_bytes = result.image_jpeg.len(),
                    elapsed_ms,
                    "phone: answered"
                );
                Some(format_phone_outcome(result))
            }
            Some(Answer::Off) => refused(format!("{name} turned Phone Bridge off.")),
            None => None,
        }
    }

    async fn phone_agent_name(&self, chat: &pb::Chat) -> String {
        let facts = crate::tool_memory::ChatFacts {
            chat_id: chat.chat_id.clone(),
            organization_id: String::new(),
            workspace_id: chat.workspace_id.clone(),
            family: None,
            nested: false,
        };
        match self.tool_memory().await {
            Ok(memory) => memory
                .input_for(&facts)
                .agents
                .into_iter()
                .find(|(id, _)| *id == chat.agent)
                .map_or_else(|| chat.agent.clone(), |(_, name)| name),
            Err(_) => chat.agent.clone(),
        }
    }
}

fn format_phone_outcome(result: pb::PhoneQueryResult) -> CallOutcome {
    if !result.ok {
        let text = if result.error.is_empty() {
            "Phone Bridge request failed.".to_string()
        } else {
            result.error
        };
        return CallOutcome::Text { text, is_error: true };
    }
    let text = if result.data_json.is_empty() {
        "{}".to_string()
    } else {
        result.data_json
    };
    if result.image_jpeg.is_empty() {
        return CallOutcome::Text { text, is_error: false };
    }
    let encoded = BASE64.encode(&result.image_jpeg);
    CallOutcome::Result(json!({
        "content": [
            { "type": "text", "text": text },
            { "type": "image", "data": encoded, "mimeType": "image/jpeg" }
        ],
        "isError": false
    }))
}

fn pick_phone<'a>(phones: &'a [pb::PhoneBridge], requested: Option<&str>) -> Result<&'a pb::PhoneBridge, String> {
    if phones.is_empty() {
        return Err("No iPhone is registered for Phone Bridge on this host.".to_string());
    }
    if let Some(wanted) = requested.filter(|s| !s.trim().is_empty()) {
        let folded = wanted.trim().to_lowercase();
        if let Some(found) = phones.iter().find(|p| p.name.to_lowercase() == folded) {
            return Ok(found);
        }
        let names: Vec<&str> = phones.iter().map(|p| p.name.as_str()).collect();
        return Err(format!("No phone named {wanted}. Registered phones: {}.", names.join(", ")));
    }
    if phones.len() == 1 {
        return Ok(&phones[0]);
    }
    let connected: Vec<&pb::PhoneBridge> = phones.iter().filter(|p| p.connected).collect();
    if connected.len() == 1 {
        return Ok(connected[0]);
    }
    let names: Vec<&str> = phones.iter().map(|p| p.name.as_str()).collect();
    Err(format!(
        "Multiple phones are registered ({}). Pass the 'phone' argument to pick one.",
        names.join(", ")
    ))
}

struct AskedPhone {
    phone: Option<String>,
    source: String,
    action: String,
    params_json: String,
    timeout_s: u32,
}

impl AskedPhone {
    fn of(arguments: &Value) -> Result<AskedPhone, String> {
        let Some(map) = arguments.as_object() else {
            return Err("arguments must be an object.".to_string());
        };
        let phone = match map.get("phone") {
            None | Some(Value::Null) => None,
            Some(Value::String(s)) => Some(s.clone()),
            Some(_) => return Err("phone must be a string.".to_string()),
        };
        let source = map
            .get("source")
            .and_then(Value::as_str)
            .map(|s| s.trim().to_ascii_lowercase())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| "source is required.".to_string())?;
        if source != "capabilities" && !PHONE_SOURCES.contains(&source.as_str()) {
            return Err(format!(
                "Unknown source '{source}'. Valid sources: capabilities, {}.",
                PHONE_SOURCES.join(", ")
            ));
        }
        let action = map
            .get("action")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| "action is required.".to_string())?
            .to_string();
        let params_json = match map.get("params") {
            None | Some(Value::Null) => "{}".to_string(),
            Some(value @ Value::Object(_)) => {
                let encoded = value.to_string();
                if encoded.len() > PHONE_PARAMS_MAX_BYTES {
                    return Err(format!("params exceeds {PHONE_PARAMS_MAX_BYTES} bytes."));
                }
                encoded
            }
            Some(_) => return Err("params must be a JSON object.".to_string()),
        };
        let max_s = PHONE_QUERY_MAX_TIMEOUT.as_secs() as u32;
        let default_s = PHONE_QUERY_DEFAULT_TIMEOUT.as_secs() as u32;
        let timeout_s = match map.get("timeout_s") {
            None | Some(Value::Null) => default_s,
            Some(Value::Number(n)) => {
                let Some(secs) = n.as_u64().and_then(|v| u32::try_from(v).ok()) else {
                    return Err(format!("timeout_s must be an integer from 1 to {max_s}."));
                };
                if secs == 0 || secs > max_s {
                    return Err(format!("timeout_s must be from 1 to {max_s}."));
                }
                secs
            }
            Some(_) => return Err(format!("timeout_s must be an integer from 1 to {max_s}.")),
        };
        Ok(AskedPhone {
            phone,
            source,
            action,
            params_json,
            timeout_s,
        })
    }
}

fn check_phone_answer(answer: &pb::AnswerPhoneQuery) -> Result<pb::PhoneQueryResult, EngineError> {
    if answer.request_id.is_empty() {
        return Err(EngineError::invalid("request_id is empty"));
    }
    let Some(result) = answer.result.clone() else {
        return Err(EngineError::invalid("result is required"));
    };
    if result.data_json.len() > PHONE_RESULT_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "phone result data_json exceeds {PHONE_RESULT_MAX_BYTES} bytes"
        )));
    }
    if result.image_jpeg.len() > PHONE_IMAGE_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "phone result image_jpeg exceeds {PHONE_IMAGE_MAX_BYTES} bytes"
        )));
    }
    if !result.ok && result.error.is_empty() {
        return Err(EngineError::invalid("a failed phone result needs an error message"));
    }
    Ok(result)
}

enum Waited {
    Answer(Option<Answer>),
    Expired,
    Ended,
}

async fn wait_phone_answer(
    phones: &PhoneTools,
    request_id: &str,
    mut answered: oneshot::Receiver<Answer>,
    deadline: tokio::time::Instant,
    ended: impl std::future::Future<Output = ()>,
) -> Waited {
    tokio::select! {
        biased;
        () = ended => {
            phones.cancel(request_id);
            Waited::Ended
        }
        got = &mut answered => Waited::Answer(got.ok()),
        () = tokio::time::sleep_until(deadline) => {
            phones.cancel(request_id);
            Waited::Expired
        }
    }
}

async fn watch_phone_end(
    inner: std::sync::Weak<crate::engine::Inner>,
    device_id: String,
    sub_id: u64,
    watcher: mpsc::Sender<pb::phone_event::Event>,
    stopped: oneshot::Receiver<()>,
    kicked: oneshot::Receiver<()>,
) {
    tokio::select! {
        () = watcher.closed() => {}
        Ok(()) = kicked => {}
        _ = stopped => return,
    }
    drop(watcher);
    let Some(inner) = inner.upgrade() else { return };
    let engine = Engine { inner };
    let updated = engine.store(|s| {
        let mut streams = engine.inner.phones.streams()?;
        let mut removed = false;
        if let Some(subs) = streams.get_mut(&device_id) {
            let before = subs.len();
            subs.retain(|sub| sub.id != sub_id);
            removed = subs.len() != before;
            if subs.is_empty() {
                streams.remove(&device_id);
            }
        }
        if !removed {
            return Ok(None);
        }
        s.set_phone_seen(&device_id, now_ms())?;
        Ok(Some(phones_now(s, &streams)?))
    });
    match updated {
        Ok(Some(list)) => engine.publish_phone(&device_id, list),
        Ok(None) => {}
        Err(error) => tracing::warn!(%error, device = %device_id, "watch_phone_end: failed to update phone state"),
    }
}
