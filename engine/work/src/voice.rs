//! Card E1001. The voice key of this engine and `start_voice`
//! (CONTRACTS-10.md section 4).
//!
//! The key lives in `state/voice.json` (`Paths::voice_file`), mode 0600,
//! written to a new file of mode 0600 and renamed:
//! `{"api_key":"…","agent_id":"…"}`. The key is a secret: it is never
//! logged and never in a reply or an error text. It leaves the host only in
//! the `xi-api-key` header of an ElevenLabs request, through the
//! HTTPS client of the outside MCP servers (`bastion_net::mcp_http`).
//!
//! Card E1101 (CONTRACTS-11.md): the same key, in the same header, gives a
//! talk its signed address (3.2 step 4), lists the voices (`list_voices`,
//! section 5), and reads the title and summary of a conversation (3.6).
//!
//! Card E1803 (CONTRACTS-18.md 2.1): the ElevenLabs row of the Vault is a
//! view on the same file (`vault_view`, `set_key_from_vault`), written by the
//! same writer (`write_state_file`), which also writes `vault.json`.
//! Card E3123: the Vault orders this host's keys for each request.
//! Only a provider rejection of a key allows trying another.

use std::io::Write;
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

use bastion_core::limits::{
    IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES, MCP_MESSAGE_MAX_BYTES, OAUTH_BODY_MAX_BYTES, VOICE_CREDITS_LOW, VOICE_START_TIMEOUT,
    VOICES_MAX,
};
use bastion_core::{EngineError, Paths, Secret};
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_net::mcp_http::{self, HttpWaits};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_term::registry::Caller;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

use crate::engine::Engine;
use crate::helpers::lock;

/// Where ElevenLabs gives a signed address of an agent (its docs of 21 Nov
/// 2026: `GET /v1/convai/conversation/get-signed-url?agent_id=…`, answer
/// `{"signed_url":"wss://…"}`).
const SIGNED_URL: &str = "https://api.elevenlabs.io/v1/convai/conversation/get-signed-url";

/// ElevenLabs' API: the base of every address of a talk (`TalkSetup::api`).
pub(crate) const API: &str = "https://api.elevenlabs.io";

/// The path of `SIGNED_URL` under `API`.
const SIGNED_PATH: &str = "/v1/convai/conversation/get-signed-url";

/// The `NOT_FOUND` of `start_voice` with no key.
pub const VOICE_OFF: &str = "Voice is off on this host. Run: bastion voice key";

/// The `TOOL_FAILED` of `start_voice` when no answer came.
pub const UNREACHABLE: &str = "ElevenLabs could not be reached.";

// The `FAILED_PRECONDITION` of `set_voice_key` from a caller that is not on
// the local socket: the rule and the text of `set_push_key`.
use crate::push_key::LOCAL_ONLY;

/// The `FAILED_PRECONDITION` of `set_voice_key` from the device `cli` once a
/// key is stored (the lead's change of 21 Nov to CONTRACTS-10.md section 4):
/// an agent on the host can speak as `cli`, so the tool only sets the first
/// key.
pub const KEY_IS_SET: &str = "A voice key is set. Change it from the app, or delete state/voice.json on the host.";

/// The `FAILED_PRECONDITION` of the Vault's ElevenLabs row with no voice
/// file to keep the agent of (CONTRACTS-18.md 2.2): the Vault holds the key
/// only, and the agent is set once with the key by the tool.
pub const NO_AGENT: &str = "Voice has no agent on this host yet. Run: bastion voice key --agent <agent_id>";

/// One write of the voice file at a time in this process (`set_voice_key`
/// and the Vault), so the look at the file and the write that follows are
/// one step.
static WRITING: Mutex<()> = Mutex::new(());

impl Engine {
    /// `set_voice_key`, off the async threads: it writes or removes a file.
    pub(crate) async fn set_voice_key(&self, set: pb::SetVoiceKey, caller: &Caller) -> Result<(), EngineError> {
        let (paths, caller) = (self.paths().clone(), caller.clone());
        tokio::task::spawn_blocking(move || set_voice_key(&paths, &caller, &set))
            .await
            .map_err(|error| EngineError::internal("set_voice_key", error))?
    }

    /// `start_voice` (section 4): a signed address of the agent of the key.
    pub(crate) async fn start_voice(&self) -> Result<pb::VoiceSession, EngineError> {
        start_voice_at(&self.paths().voice_file(), SIGNED_URL, false).await
    }

    /// `list_voices` (CONTRACTS-11.md section 5): the voices of the account
    /// of the key, in ElevenLabs' order.
    pub(crate) async fn list_voices(&self) -> Result<pb::VoiceList, EngineError> {
        // Part 23: Bastion's own agent speaks with the voices of every provider with a key.
        if self.store_blocking(|engine| Ok(engine.own_agent_talks())).await? {
            return self.all_voices().await;
        }
        self.elevenlabs_voices().await
    }

    /// The voices of the ElevenLabs account of the key, in ElevenLabs' order.
    pub(crate) async fn elevenlabs_voices(&self) -> Result<pb::VoiceList, EngineError> {
        let setup = self.talk_setup();
        voices_at(&self.paths().voice_file(), &setup.api, setup.loopback, false).await
    }

    pub(crate) async fn speech_voices(&self) -> Result<pb::VoiceList, EngineError> {
        let setup = self.talk_setup();
        let mut order = Vec::new();
        let (list, owner) = voice_list(&self.paths().voice_file(), &setup.api, setup.loopback, Some(&mut order)).await?;
        let listing = SpeechVoices {
            order,
            owner,
            ids: list.voices.iter().map(|voice| voice.voice_id.clone()).collect(),
        };
        let engine = self.clone();
        crate::helpers::blocking(move || {
            // A previous order's late reply must not replace a newer listing.
            let guard = crate::vault::lock();
            let Some((primary, _)) = vault_view(engine.paths())? else {
                return Ok(());
            };
            let keys =
                crate::vault::ordered_keys_locked(&guard, engine.paths(), crate::voice_providers::ELEVENLABS_ID, "", primary.expose())?;
            if listing.matches(&keys) {
                *lock(&engine.inner.speech_voices) = Some(listing);
            }
            Ok(())
        })
        .await?;
        Ok(list)
    }
}

/// A private voice can belong to a lower-priority account. An owner edit
/// takes precedence over the last successful listing.
pub(crate) struct SpeechVoices {
    order: Vec<TalkKey>,
    owner: TalkKey,
    ids: Vec<String>,
}

impl SpeechVoices {
    fn matches(&self, keys: &[Secret]) -> bool {
        self.order.iter().copied().eq(keys.iter().map(TalkKey::of))
    }

    pub(crate) fn prioritize(&self, voice: &str, keys: &mut [Secret]) {
        if self.ids.iter().any(|id| id == voice)
            && self.matches(keys)
            && let Some(index) = self.order.iter().position(|key| *key == self.owner)
        {
            keys[..=index].rotate_right(1);
        }
    }
}

pub(crate) async fn voices_at(file: &Path, api: &str, loopback: bool, require_speech: bool) -> Result<pb::VoiceList, EngineError> {
    let mut order = Vec::new();
    voice_list(file, api, loopback, require_speech.then_some(&mut order))
        .await
        .map(|(list, _)| list)
}

async fn voice_list(
    file: &Path,
    api: &str,
    loopback: bool,
    order: Option<&mut Vec<TalkKey>>,
) -> Result<(pb::VoiceList, TalkKey), EngineError> {
    let url = format!("{api}/v2/voices?page_size={VOICES_MAX}");
    let (answer, owner) = request_with_key(file, |_| url, MCP_MESSAGE_MAX_BYTES, loopback, None, order.map(|keys| (api, keys))).await?;
    Ok((voices_of(answer.status, &answer.body)?, owner))
}

/// Kept only in memory for a talk part and its summary requests, or the last voice list.
/// Never persist a reusable credential or treat its position in the list as identity.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct TalkKey([u8; 32]);

impl TalkKey {
    fn of(key: &Secret) -> Self {
        Self(Sha256::digest(key.expose().as_bytes()).into())
    }
}

#[cfg(test)]
async fn talk_address(file: &Path, api: &str, loopback: bool) -> Result<String, EngineError> {
    open_address(file, api, loopback).await.map(|(address, _)| address)
}

/// The signed address of a talk (CONTRACTS-11.md 3.2 step 4), as
/// `start_voice` gets it, from ElevenLabs at `api`. `loopback`: a test, whose
/// server on this Mac may also answer a `ws://` address on this Mac.
pub(crate) async fn open_address(file: &Path, api: &str, loopback: bool) -> Result<(String, TalkKey), EngineError> {
    let signed_url = format!("{api}{SIGNED_PATH}");
    let url = |agent_id: &str| format!("{signed_url}?agent_id={}", query_value(agent_id));
    let (answer, key) = request_with_key(file, url, OAUTH_BODY_MAX_BYTES, loopback, None, None).await?;
    if loopback
        && answer.status == 200
        && let Ok(value) = serde_json::from_slice::<Value>(&answer.body)
        && let Some(address) = value.get("signed_url").and_then(Value::as_str)
        && address.starts_with("ws://127.0.0.1:")
    {
        return Ok((address.to_string(), key));
    }
    session_of(answer.status, &answer.body).map(|session| (session.signed_url, key))
}

/// The close code of ElevenLabs for a talk it will not start: "The AI agent
/// you are trying to reach is not available." On 22 Nov 2026 it was the
/// credits of the account that ran out (CONTRACTS-11.md 3.2).
pub(crate) const AGENT_UNAVAILABLE: u16 = 3000;

/// The line for the owner when ElevenLabs closed a talk with `code` and
/// `reason` (CONTRACTS-11.md 3.2). For `AGENT_UNAVAILABLE` the credits of
/// the plan tell the cause: below `VOICE_CREDITS_LOW` left, the credits ran
/// out; a key that may not read them (no "User, Read") gives the likely
/// cause. Any other code: ElevenLabs' own reason.
pub(crate) async fn refusal(file: &Path, api: &str, loopback: bool, code: u16, reason: &str, key: Option<TalkKey>) -> String {
    if code != AGENT_UNAVAILABLE {
        return match reason {
            "" => format!("ElevenLabs refused the talk (code {code})."),
            reason => format!("ElevenLabs refused the talk: {reason}"),
        };
    }
    match account_credits(file, api, loopback, key).await {
        Some((left, limit)) if left < VOICE_CREDITS_LOW => format!(
            "ElevenLabs credits ran out: {} of {} left this month. Add credits in ElevenLabs.",
            grouped(left),
            grouped(limit)
        ),
        Some((left, limit)) => format!(
            "ElevenLabs refused the talk: {reason} Credits are not the cause ({} of {} left).",
            grouped(left),
            grouped(limit)
        ),
        None => "ElevenLabs refused the talk. Its credits most likely ran out: check them in ElevenLabs.".to_string(),
    }
}

/// The credits of the plan of the key, as (left, limit), from
/// `GET <api>/v1/user/subscription`. `None` when ElevenLabs does not say: a
/// key with no "User, Read" gets a 401, which is logged at `info` only.
#[cfg(test)]
async fn credits(file: &Path, api: &str, loopback: bool) -> Option<(i64, i64)> {
    account_credits(file, api, loopback, None).await
}

async fn account_credits(file: &Path, api: &str, loopback: bool, key: Option<TalkKey>) -> Option<(i64, i64)> {
    let url = format!("{api}/v1/user/subscription");
    let (answer, _) = match request_with_key(file, |_| url, OAUTH_BODY_MAX_BYTES, loopback, key, None).await {
        Ok(result) => result,
        Err(cause) => {
            tracing::warn!(%cause, "could not read ElevenLabs credits");
            return None;
        }
    };
    if answer.status != 200 {
        tracing::info!(status = answer.status, "ElevenLabs did not give the credits of the plan");
        return None;
    }
    let value: Value = serde_json::from_slice(&answer.body).ok()?;
    let used = value.get("character_count")?.as_i64()?;
    let limit = value.get("character_limit")?.as_i64()?;
    Some(((limit - used).max(0), limit))
}

/// `n` with a comma every three digits: 10000 is "10,000".
fn grouped(n: i64) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (index, digit) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index).is_multiple_of(3) && digit.is_ascii_digit() {
            out.push(',');
        }
        out.push(digit);
    }
    out
}

/// The title and summary of a conversation of ElevenLabs (CONTRACTS-11.md
/// 3.6): `GET <api>/v1/convai/conversations/<conversation_id>`. `Some` once
/// its `status` is `done`: `analysis.call_summary_title` and
/// `analysis.transcript_summary`, each trimmed and cut at
/// `IDEA_TITLE_MAX_BYTES` and `IDEA_TEXT_MAX_BYTES`. `None`: not yet, also
/// a `done` with both empty. The body holds the whole talk: no byte of it
/// goes to the log or an error.
pub(crate) async fn conversation_summary(
    file: &Path,
    api: &str,
    loopback: bool,
    conversation_id: &str,
) -> Result<Option<(String, String)>, EngineError> {
    summary_for(file, api, loopback, conversation_id, None).await
}

pub(crate) async fn summary_for(
    file: &Path,
    api: &str,
    loopback: bool,
    conversation_id: &str,
    key: Option<TalkKey>,
) -> Result<Option<(String, String)>, EngineError> {
    let url = format!("{api}/v1/convai/conversations/{}", query_value(conversation_id));
    let (answer, _) = request_with_key(file, |_| url, MCP_MESSAGE_MAX_BYTES, loopback, key, None).await?;
    if answer.status != 200 {
        return Err(EngineError::new(
            ErrorCode::ToolFailed,
            format!("ElevenLabs refused to give the summary (HTTP {}).", answer.status),
        ));
    }
    let value: Value = serde_json::from_slice(&answer.body)
        .map_err(|_| EngineError::new(ErrorCode::ToolFailed, "ElevenLabs gave a summary that is not JSON."))?;
    if value.get("status").and_then(Value::as_str) != Some("done") {
        return Ok(None);
    }
    let text = |key: &str, max: usize| {
        let text = value["analysis"][key].as_str().unwrap_or("").trim();
        text[..text.floor_char_boundary(max)].trim_end().to_string()
    };
    let (title, summary) = (
        text("call_summary_title", IDEA_TITLE_MAX_BYTES),
        text("transcript_summary", IDEA_TEXT_MAX_BYTES),
    );
    // `done` before its analysis is written: ask again at the next wait.
    if title.is_empty() && summary.is_empty() {
        return Ok(None);
    }
    Ok(Some((title, summary)))
}

/// The voices of an answer of `GET /v2/voices` (CONTRACTS-11.md section 5):
/// each voice's `voice_id`, `name`, `description` (else its labels joined
/// with ", ") and `preview_url`, at most `VOICES_MAX`. A voice with no
/// `voice_id` is skipped; a 200 with no voices is an empty list. Anything
/// but a 200 with JSON is `TOOL_FAILED`
/// "ElevenLabs refused to list the voices (HTTP <status>).". A provider
/// error can echo the request, so the body stays out of logs.
fn voices_of(status: u16, body: &[u8]) -> Result<pb::VoiceList, EngineError> {
    let answered = (status == 200).then(|| serde_json::from_slice::<Value>(body).ok()).flatten();
    let Some(answered) = answered else {
        tracing::warn!(status, "ElevenLabs refused to list the voices");
        return Err(EngineError::new(
            ErrorCode::ToolFailed,
            format!("ElevenLabs refused to list the voices (HTTP {status})."),
        ));
    };
    let listed = answered.get("voices").and_then(Value::as_array).cloned().unwrap_or_default();
    let text = |voice: &Value, key: &str| voice.get(key).and_then(Value::as_str).unwrap_or("").trim().to_string();
    let voices = listed
        .iter()
        .filter(|voice| !text(voice, "voice_id").is_empty())
        .take(VOICES_MAX)
        .map(|voice| {
            let mut description = text(voice, "description");
            if description.is_empty()
                && let Some(labels) = voice.get("labels").and_then(Value::as_object)
            {
                let labels: Vec<&str> = labels
                    .values()
                    .filter_map(Value::as_str)
                    .filter(|label| !label.is_empty())
                    .collect();
                description = labels.join(", ");
            }
            pb::Voice {
                voice_id: text(voice, "voice_id"),
                name: text(voice, "name"),
                description,
                preview_url: text(voice, "preview_url"),
                ..Default::default()
            }
        })
        .collect();
    Ok(pb::VoiceList { voices })
}

/// `set_voice_key { api_key, agent_id }` (section 4), from `caller`:
///
/// 1. Not `caller.local`: `FAILED_PRECONDITION` `LOCAL_ONLY` (the caller rule
///    of `set_push_key`, CONTRACTS-7.md 8.1), nothing changes.
/// 2. From the device `cli` while the voice file exists (any file there,
///    also one that does not parse): `FAILED_PRECONDITION` `KEY_IS_SET`,
///    also for an empty key (`bastion voice off`). A file that cannot be
///    looked at is `INTERNAL` with its cause: the rule fails closed.
///    A dormant ElevenLabs backup is still a stored credential.
/// 3. Both are trimmed. An empty `api_key` removes the file (a missing one
///    is fine): voice is off, and `agent_id` is not looked at.
/// 4. Else each must be non-empty printable ASCII with no space, else
///    `INVALID_ARGUMENT` with a text that names the field and never holds
///    its value.
/// 5. The file is written to a new file of mode 0600 in the state folder
///    (made with mode 0700 when missing), synced, and renamed over
///    `voice.json`. A step that fails is `INTERNAL` with its cause, and the
///    new file is removed.
pub fn set_voice_key(paths: &Paths, caller: &Caller, set: &pb::SetVoiceKey) -> Result<(), EngineError> {
    if !caller.local {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, LOCAL_ONLY));
    }
    let file = paths.voice_file();
    // Take the Vault lock before the voice writer, as when changing a provider from Settings.
    let api_key = set.api_key.trim();
    let guard = crate::vault::lock();
    let _one = lock(&WRITING);
    if caller.device_id == CLI_DEVICE_ID {
        require_absent(&file, KEY_IS_SET)?;
        if crate::vault::has_voice_backups(&guard, paths)? {
            return Err(EngineError::new(
                ErrorCode::FailedPrecondition,
                "The Vault has saved ElevenLabs keys. Change the agent or remove the alternatives from the Mac app.",
            ));
        }
    }
    if api_key.is_empty() {
        return remove_voice_file(paths);
    }
    let agent_id = set.agent_id.trim();
    validate_voice_key(api_key, agent_id)?;
    crate::vault::check_locked_primary(&guard, paths, crate::voice_providers::ELEVENLABS_ID, "", api_key)?;
    write_voice_file(paths, api_key, agent_id)
}

fn require_absent(file: &Path, message: &str) -> Result<(), EngineError> {
    match std::fs::symlink_metadata(file) {
        Ok(_) => Err(EngineError::new(ErrorCode::FailedPrecondition, message)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(EngineError::internal(&format!("cannot look at {}", file.display()), error)),
    }
}

fn validate_voice_key(api_key: &str, agent_id: &str) -> Result<(), EngineError> {
    if !is_token(api_key) {
        return Err(EngineError::invalid("api_key must be printable ASCII with no space"));
    }
    if !is_token(agent_id) {
        return Err(EngineError::invalid("agent_id must be printable ASCII with no space"));
    }
    Ok(())
}

/// A damaged file is not proof that the original is absent.
pub(crate) fn configure_from_vault(
    _guard: &std::sync::MutexGuard<'_, ()>,
    paths: &Paths,
    set: &pb::SetVoiceKey,
) -> Result<(), EngineError> {
    let _one = lock(&WRITING);
    require_absent(
        &paths.voice_file(),
        "The ElevenLabs configuration already exists. Refresh the Vault.",
    )?;
    let api_key = set.api_key.trim();
    let agent_id = set.agent_id.trim();
    validate_voice_key(api_key, agent_id)?;
    write_voice_file(paths, api_key, agent_id)
}

/// The ElevenLabs row of the Vault (CONTRACTS-18.md 2.1): the key of the
/// voice file and when the file was written, in ms. `None` with no file, or
/// a file with no key that `start_voice` would use. A file that cannot be
/// looked at is `INTERNAL` with its cause, never a byte of it.
pub(crate) fn vault_view(paths: &Paths) -> Result<Option<(Secret, i64)>, EngineError> {
    let file = paths.voice_file();
    let bytes = match std::fs::read(&file) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(EngineError::internal(&format!("cannot read {}", file.display()), error)),
    };
    let Some(api_key) = voice_fields(&bytes).0 else {
        return Ok(None);
    };
    Ok(written_ms(&file)?.map(|set_ms| (Secret::new(api_key), set_ms)))
}

/// When `file` was last written, in ms since 1970. `None` when it is gone:
/// removed since it was read, voice is off.
fn written_ms(file: &Path) -> Result<Option<i64>, EngineError> {
    match std::fs::metadata(file).and_then(|metadata| metadata.modified()) {
        Ok(written) => Ok(Some(
            written
                .duration_since(std::time::UNIX_EPOCH)
                .map_or(0, |since| since.as_millis() as i64),
        )),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(EngineError::internal(&format!("cannot read {}", file.display()), error)),
    }
}

/// The Vault sets (`Some`, a key the Vault checked) or clears (`None`) the
/// ElevenLabs key (CONTRACTS-18.md 2.2), with the writer and the lock of
/// `set_voice_key` and the same effect: a talk reads the file at its start,
/// and no file is voice off. The guard of the Vault (an approver, not `cli`)
/// replaces `LOCAL_ONLY` and `KEY_IS_SET` here. A key keeps the agent of the
/// file; with no file, or one with no agent, it is `FAILED_PRECONDITION`
/// `NO_AGENT`, and nothing changes.
pub(crate) fn set_key_from_vault(paths: &Paths, api_key: Option<&str>) -> Result<(), EngineError> {
    let file = paths.voice_file();
    // A panic of another call holds no state to fear: each call looks at the disk again.
    let _one = WRITING.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    let Some(api_key) = api_key else {
        return remove_voice_file(paths);
    };
    let bytes = match std::fs::read(&file) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Vec::new(),
        Err(error) => return Err(EngineError::internal(&format!("cannot read {}", file.display()), error)),
    };
    let Some(agent_id) = voice_fields(&bytes).1 else {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, NO_AGENT));
    };
    write_voice_file(paths, api_key, &agent_id)
}

/// Removes the voice file: voice is off. A missing file is fine.
fn remove_voice_file(paths: &Paths) -> Result<(), EngineError> {
    let file = paths.voice_file();
    if let Some((old, _)) = vault_view(paths)? {
        crate::vault::retire_labels(paths, crate::voice_providers::ELEVENLABS_ID, old.expose())?;
    }
    match std::fs::remove_file(&file) {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(EngineError::internal(&format!("cannot remove {}", file.display()), error)),
    }
}

/// Writes the voice file of a checked key and agent.
fn write_voice_file(paths: &Paths, api_key: &str, agent_id: &str) -> Result<(), EngineError> {
    let text = json!({"api_key": api_key, "agent_id": agent_id}).to_string();
    let file = paths.voice_file();
    // The masked Vault uses this file's mtime as its revision. An older client
    // can replace the key within the same millisecond as a checked write.
    let minimum = match written_ms(&file)? {
        Some(previous) => {
            let next = crate::vault::key_set_ms(crate::engine::now_ms() as i64, Some(previous))?;
            Some(
                std::time::UNIX_EPOCH
                    .checked_add(std::time::Duration::from_millis(next as u64))
                    .ok_or_else(|| EngineError::invalid("Invalid key timestamp."))?,
            )
        }
        None => None,
    };
    if let Some((old, _)) = vault_view(paths)?
        && old.expose() != api_key
    {
        crate::vault::retire_labels(paths, crate::voice_providers::ELEVENLABS_ID, old.expose())?;
    }
    write_state_file_since(paths, &file, text.as_bytes(), minimum)
}

/// Writes `bytes` as `file`, a file of the state folder of `paths` (the
/// voice file, and `vault.json` of CONTRACTS-18.md 2.1): the folder is made
/// with mode 0700 when missing (one that exists keeps its mode), the bytes go
/// to a new file of mode 0600 in it, synced, and renamed over `file`, then
/// the folder is synced. A step that fails is `INTERNAL` with its cause, and
/// the new file is removed.
pub(crate) fn write_state_file(paths: &Paths, file: &Path, bytes: &[u8]) -> Result<(), EngineError> {
    write_state_file_since(paths, file, bytes, None)
}

fn write_state_file_since(paths: &Paths, file: &Path, bytes: &[u8], minimum: Option<std::time::SystemTime>) -> Result<(), EngineError> {
    let state = paths.state();
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&state)
        .map_err(|error| EngineError::internal(&format!("cannot make {}", state.display()), error))?;
    let new = new_path(file);
    crate::helpers::write_via(&new, file, 0o600, |opened| {
        opened.write_all(bytes)?;
        // Establish the new revision before publication, or leave the original intact.
        if let Some(minimum) = minimum
            && opened.metadata()?.modified()? < minimum
        {
            opened.set_modified(minimum)?;
            if opened.metadata()?.modified()? < minimum {
                return Err(std::io::Error::other("could not advance the voice key timestamp"));
            }
        }
        Ok(())
    })
    .map_err(|error| EngineError::internal(&format!("cannot write {}", file.display()), error))
}

/// `start_voice` with the voice file `file` and the address `signed_url` of
/// ElevenLabs. `loopback` lets a test give an `http` address on this Mac;
/// the engine gives `SIGNED_URL` and false.
///
/// No file: `NOT_FOUND` `VOICE_OFF`. A file that cannot be read or does not
/// parse: `INTERNAL`, with no byte of it. Else a `GET` of
/// `<signed_url>?agent_id=<agent_id>` with the header `xi-api-key`, within
/// `VOICE_START_TIMEOUT`, and its answer read by `session_of`. No answer
/// (no connection, no TLS, too slow, a body too large): `TOOL_FAILED`
/// `UNREACHABLE`, and the cause goes to the log.
async fn start_voice_at(file: &Path, signed_url: &str, loopback: bool) -> Result<pb::VoiceSession, EngineError> {
    let url = |agent_id: &str| format!("{signed_url}?agent_id={}", query_value(agent_id));
    let answer = get_with_key(file, url, OAUTH_BODY_MAX_BYTES, loopback).await?;
    session_of(answer.status, &answer.body)
}

/// A `GET` of ElevenLabs with this host's keys in Vault order. Only an
/// explicit key refusal allows another attempt, within the original
/// `VOICE_START_TIMEOUT` deadline. The body is limited to
/// `max_bytes`. `url` gets the `agent_id` of the file. No file: `NOT_FOUND`
/// `VOICE_OFF`. No answer (no connection, no TLS, too slow, a body too
/// large): `TOOL_FAILED` `UNREACHABLE`, and the cause goes to the log.
async fn get_with_key(
    file: &Path,
    url: impl FnOnce(&str) -> String,
    max_bytes: usize,
    loopback: bool,
) -> Result<mcp_http::HttpAnswer, EngineError> {
    request_with_key(file, url, max_bytes, loopback, None, None)
        .await
        .map(|(answer, _)| answer)
}

async fn request_with_key(
    file: &Path,
    url: impl FnOnce(&str) -> String,
    max_bytes: usize,
    loopback: bool,
    account: Option<TalkKey>,
    speech: Option<(&str, &mut Vec<TalkKey>)>,
) -> Result<(mcp_http::HttpAnswer, TalkKey), EngineError> {
    let (api_key, agent_id) = read_voice_file(file).await?;
    let original = Secret::new(api_key);
    let mut keys = crate::vault::keys_for_voice_file(file, original.expose()).await?;
    if let Some(owner) = account {
        keys.retain(|key| TalkKey::of(key) == owner);
    }
    // Capture the exact candidates used for discovery. A Vault edit can race the HTTP request.
    let speech_api = speech.map(|(api, order)| {
        order.extend(keys.iter().map(TalkKey::of));
        api
    });
    let url = url(&agent_id);
    let waits = HttpWaits {
        connect: VOICE_START_TIMEOUT,
        answer: VOICE_START_TIMEOUT,
    };
    let deadline = tokio::time::Instant::now() + VOICE_START_TIMEOUT;
    let mut keys = keys.iter().peekable();
    while let Some(key) = keys.next() {
        // A list can include private voices. The account that can speak must also supply the list.
        if let Some(api) = speech_api {
            let check = crate::voice_providers::elevenlabs_probe(key.expose(), api, loopback);
            match tokio::time::timeout_at(deadline, check).await {
                Ok(Ok(())) => {}
                Ok(Err((Some(status), _))) if crate::vault::key_refused(status) && keys.peek().is_some() => continue,
                Ok(Err((_, cause))) => return Err(EngineError::new(ErrorCode::ToolFailed, cause)),
                Err(_) => {
                    tracing::warn!(wait = ?VOICE_START_TIMEOUT, "ElevenLabs did not answer the voice check in time");
                    return Err(EngineError::new(ErrorCode::ToolFailed, UNREACHABLE));
                }
            }
        }
        let headers = [("xi-api-key", key.expose()), ("accept", "application/json")];
        let call = crate::voice_providers::requests::request("GET", &url, &headers, None, max_bytes, waits, loopback);
        match tokio::time::timeout_at(deadline, call).await {
            Ok(Ok(answer)) if crate::vault::key_refused(answer.status) && keys.peek().is_some() => continue,
            Ok(Ok(answer)) => return Ok((answer, TalkKey::of(key))),
            Ok(Err(error)) => tracing::warn!(%error, "ElevenLabs could not be reached"),
            Err(_) => tracing::warn!(wait = ?VOICE_START_TIMEOUT, "ElevenLabs did not answer in time"),
        }
        return Err(EngineError::new(ErrorCode::ToolFailed, UNREACHABLE));
    }
    Err(EngineError::not_found(VOICE_OFF))
}

/// What an answer of ElevenLabs gives (section 4): a 200 with a JSON body
/// whose `signed_url` is a text that starts with `wss://` is the session.
/// Anything else is `TOOL_FAILED` "ElevenLabs refused the voice key (HTTP
/// <status>).". Never log the body: a signed address grants access,
/// and an error might echo the request.
fn session_of(status: u16, body: &[u8]) -> Result<pb::VoiceSession, EngineError> {
    if status == 200
        && let Ok(value) = serde_json::from_slice::<Value>(body)
        && let Some(signed_url) = value.get("signed_url").and_then(Value::as_str)
        && signed_url.starts_with("wss://")
    {
        return Ok(pb::VoiceSession {
            signed_url: signed_url.to_string(),
        });
    }
    tracing::warn!(status, "ElevenLabs refused to give a signed address");
    Err(EngineError::new(
        ErrorCode::ToolFailed,
        format!("ElevenLabs refused the voice key (HTTP {status})."),
    ))
}

/// The key and the agent of the voice file, or `NOT_FOUND` `VOICE_OFF` when
/// there is none. No error holds a byte of the file.
async fn read_voice_file(file: &Path) -> Result<(String, String), EngineError> {
    let bytes = match tokio::fs::read(file).await {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Err(EngineError::not_found(VOICE_OFF)),
        Err(error) => return Err(EngineError::internal(&format!("cannot read {}", file.display()), error)),
    };
    match voice_fields(&bytes) {
        (Some(api_key), Some(agent_id)) => Ok((api_key, agent_id)),
        _ => Err(EngineError::internal(
            &file.display().to_string(),
            "it does not hold an api_key and an agent_id",
        )),
    }
}

/// The `api_key` and the `agent_id` of the bytes of a voice file, each when
/// it is there and `is_token`. Bytes that are not JSON hold neither.
/// The ElevenLabs key of `state/voice.json`, for its voices in part 23.
pub(crate) fn elevenlabs_key(paths: &Paths) -> Option<String> {
    let bytes = std::fs::read(paths.voice_file()).ok()?;
    voice_fields(&bytes).0
}

fn voice_fields(bytes: &[u8]) -> (Option<String>, Option<String>) {
    let value: Value = serde_json::from_slice(bytes).unwrap_or(Value::Null);
    let text = |name: &str| {
        value
            .get(name)
            .and_then(Value::as_str)
            .filter(|text| is_token(text))
            .map(str::to_string)
    };
    (text("api_key"), text("agent_id"))
}

/// Non-empty printable ASCII with no space (section 4).
pub(crate) fn is_token(text: &str) -> bool {
    !text.is_empty() && text.bytes().all(|byte| (0x21..=0x7e).contains(&byte))
}

/// `text` as a value of a URL query: every byte other than `A-Z a-z 0-9 - . _ ~`
/// as `%XX`.
fn query_value(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            out.push(char::from(byte));
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

/// A new file of this process beside `file`, with a name of its own for each
/// call: `voice.json.<pid>-<n>.new` for `voice.json`.
fn new_path(file: &Path) -> PathBuf {
    static CALLS: AtomicU64 = AtomicU64::new(0);
    let call = CALLS.fetch_add(1, Ordering::Relaxed);
    let mut name = file.as_os_str().to_owned();
    name.push(format!(".{}-{call}.new", std::process::id()));
    PathBuf::from(name)
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;
    use std::sync::{Arc, Mutex};

    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    use super::*;

    /// A stand-in, not the form of a real key.
    const KEY: &str = "test-voice-key";

    /// The app on the local socket of the engine.
    fn local() -> Caller {
        Caller {
            device_id: "mac-app".into(),
            local: true,
            connection: 1,
            peer_pid: None,
        }
    }

    /// The tool `bastion`, or an agent on the host that runs it.
    fn cli() -> Caller {
        Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            connection: 3,
            peer_pid: None,
        }
    }

    fn set(api_key: &str, agent_id: &str) -> pb::SetVoiceKey {
        pb::SetVoiceKey {
            api_key: api_key.into(),
            agent_id: agent_id.into(),
        }
    }

    #[test]
    fn e1001_set_voice_key_writes_a_file_of_mode_0600_and_an_empty_key_removes_it() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        set_voice_key(&paths, &local(), &set(&format!("  {KEY}\n"), " agent_test ")).expect("set");
        let file = paths.voice_file();
        let mode = std::fs::metadata(&file).expect("the file").permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        let value: Value = serde_json::from_slice(&std::fs::read(&file).expect("read")).expect("JSON");
        assert_eq!(value, json!({"api_key": KEY, "agent_id": "agent_test"}));
        let state_mode = std::fs::metadata(paths.state()).expect("state").permissions().mode() & 0o777;
        assert_eq!(state_mode, 0o700);
        // No new file is left beside it.
        let names: Vec<String> = std::fs::read_dir(paths.state())
            .expect("list")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, ["voice.json"]);

        // A second key replaces the first.
        set_voice_key(&paths, &local(), &set("other-test-key", "agent_two")).expect("set again");
        let value: Value = serde_json::from_slice(&std::fs::read(&file).expect("read")).expect("JSON");
        assert_eq!(value["agent_id"], "agent_two");

        // An empty key: voice off, the agent is not looked at; twice is fine.
        set_voice_key(&paths, &local(), &set("  ", "not looked at")).expect("off");
        assert!(!file.exists());
        set_voice_key(&paths, &local(), &set("", "")).expect("off again");
    }

    #[test]
    fn e1001_the_tool_sets_only_the_first_voice_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        // No key yet: the tool may turn voice off (nothing to do), then set the first key.
        set_voice_key(&paths, &cli(), &set("", "")).expect("off with no key");
        set_voice_key(&paths, &cli(), &set(KEY, "agent_one")).expect("the first key");
        let file = paths.voice_file();
        let before = std::fs::read(&file).expect("read");
        // A key is set: the tool can neither change it nor turn voice off.
        for asked in [set("other-test-key", "agent_two"), set("", "")] {
            let error = set_voice_key(&paths, &cli(), &asked).expect_err("a key is set");
            assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, KEY_IS_SET));
        }
        assert_eq!(std::fs::read(&file).expect("read"), before);
        // A file that does not parse counts as a key too.
        std::fs::write(&file, "not json").expect("write");
        let error = set_voice_key(&paths, &cli(), &set(KEY, "agent_one")).expect_err("a file is there");
        assert_eq!(error.message, KEY_IS_SET);
        // The app on the local socket keeps its rules: it changes the key and turns voice off.
        set_voice_key(&paths, &local(), &set("other-test-key", "agent_two")).expect("the app changes it");
        set_voice_key(&paths, &local(), &set("", "")).expect("the app turns it off");
        assert!(!file.exists());
        // With the file gone, the tool may set a first key again.
        set_voice_key(&paths, &cli(), &set(KEY, "agent_one")).expect("a first key again");
    }

    #[test]
    fn e1001_set_voice_key_refuses_a_remote_caller_and_a_bad_value() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let remote = Caller {
            device_id: "phone".into(),
            local: false,
            connection: 2,
            peer_pid: None,
        };
        let error = set_voice_key(&paths, &remote, &set(KEY, "agent")).expect_err("remote");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::FailedPrecondition, LOCAL_ONLY));
        for (api_key, agent_id, field) in [
            (KEY, "", "agent_id"),
            (KEY, "agent one", "agent_id"),
            ("key with space", "agent", "api_key"),
            ("clé-test", "agent", "api_key"),
            ("key\u{7f}", "agent", "api_key"),
        ] {
            let error = set_voice_key(&paths, &local(), &set(api_key, agent_id)).expect_err(field);
            assert_eq!(error.code, ErrorCode::InvalidArgument, "{field}");
            assert!(error.message.starts_with(field), "{}", error.message);
            assert!(!error.message.contains(api_key), "the key is never in an error");
        }
        assert!(!paths.voice_file().exists());
    }

    #[tokio::test]
    async fn e1001_start_voice_with_no_key_is_not_found() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        let error = start_voice_at(&paths.voice_file(), SIGNED_URL, false).await.expect_err("no key");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::NotFound, VOICE_OFF));
    }

    /// A one-request HTTP server on this Mac: it keeps the request and
    /// answers `status` with `body`.
    async fn fake(status: u16, body: &'static str) -> (String, Arc<Mutex<String>>) {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let address = listener.local_addr().expect("address");
        let seen = Arc::new(Mutex::new(String::new()));
        let kept = seen.clone();
        tokio::spawn(async move {
            let Ok((mut socket, _)) = listener.accept().await else { return };
            let mut request = Vec::new();
            let mut buffer = [0u8; 1024];
            while !request.windows(4).any(|end| end == b"\r\n\r\n") {
                match socket.read(&mut buffer).await {
                    Ok(0) | Err(_) => break,
                    Ok(n) => request.extend_from_slice(&buffer[..n]),
                }
            }
            *kept.lock().expect("lock") = String::from_utf8_lossy(&request).into_owned();
            let answer = format!(
                "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                body.len()
            );
            let _ = socket.write_all(answer.as_bytes()).await;
        });
        (
            format!("http://127.0.0.1:{}/v1/convai/conversation/get-signed-url", address.port()),
            seen,
        )
    }

    #[tokio::test]
    async fn e1001_start_voice_asks_elevenlabs_with_the_key_in_a_header() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        set_voice_key(&paths, &local(), &set(KEY, "agent_a&b")).expect("set");

        let (url, seen) = fake(
            200,
            r#"{"signed_url":"wss://api.elevenlabs.io/v1/convai/conversation?agent_id=x&conversation_signature=y"}"#,
        )
        .await;
        let session = start_voice_at(&paths.voice_file(), &url, true).await.expect("a session");
        assert_eq!(
            session.signed_url,
            "wss://api.elevenlabs.io/v1/convai/conversation?agent_id=x&conversation_signature=y"
        );
        let request = seen.lock().expect("lock").clone();
        assert!(
            request.starts_with("GET /v1/convai/conversation/get-signed-url?agent_id=agent_a%26b HTTP/1.1\r\n"),
            "{request}"
        );
        assert!(request.to_lowercase().contains(&format!("xi-api-key: {KEY}\r\n")), "{request}");

        // A refusal names the status and never the key.
        let (url, _) = fake(401, r#"{"detail":{"status":"invalid_api_key"}}"#).await;
        let error = start_voice_at(&paths.voice_file(), &url, true).await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert_eq!(error.message, "ElevenLabs refused the voice key (HTTP 401).");
        assert!(!error.message.contains(KEY));

        // No server: unreachable.
        let closed = tokio::net::TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = closed.local_addr().expect("address").port();
        drop(closed);
        let url = format!("http://127.0.0.1:{port}/v1/convai/conversation/get-signed-url");
        let error = start_voice_at(&paths.voice_file(), &url, true).await.expect_err("unreachable");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed, UNREACHABLE));
    }

    #[test]
    fn e1001_only_a_wss_address_in_a_200_is_a_session() {
        let good = session_of(200, br#"{"signed_url":"wss://example.test/x"}"#).expect("good");
        assert_eq!(good.signed_url, "wss://example.test/x");
        for (status, body) in [
            (200, &br#"{"signed_url":"https://example.test/x"}"#[..]),
            (200, br#"{"signed_url":3}"#),
            (200, br#"{}"#),
            (200, b"not json"),
            (422, br#"{"signed_url":"wss://example.test/x"}"#),
            (500, b""),
        ] {
            let error = session_of(status, body).expect_err("refused");
            assert_eq!(error.code, ErrorCode::ToolFailed);
            assert_eq!(error.message, format!("ElevenLabs refused the voice key (HTTP {status})."));
        }
    }

    #[test]
    fn e1803_a_voice_file_removed_after_its_read_is_no_key() {
        let dir = tempfile::tempdir().expect("temp dir");
        let paths = Paths::new(dir.path());
        set_voice_key(&paths, &local(), &set(KEY, "agent_test")).expect("set");
        let file = paths.voice_file();
        let written = std::fs::metadata(&file).expect("the file").modified().expect("mtime");
        let written = written.duration_since(std::time::UNIX_EPOCH).expect("after 1970").as_millis() as i64;
        assert_eq!(written_ms(&file).expect("its time"), Some(written));
        let (key, set_ms) = vault_view(&paths).expect("the view").expect("a key");
        assert_eq!((key.expose(), set_ms), (KEY, written));
        // Removed between the read and the look at its time: no key, not an error.
        std::fs::remove_file(&file).expect("remove");
        assert_eq!(written_ms(&file).expect("no error"), None);
        assert_eq!(vault_view(&paths).expect("no error"), None);
    }

    #[test]
    fn e1101_the_signed_url_is_under_the_api() {
        assert_eq!(SIGNED_URL, format!("{API}{SIGNED_PATH}"));
    }

    #[test]
    fn e1101_voices_are_read_from_a_recorded_answer() {
        let body =
            std::fs::read(concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/voice/voices.json")).expect("the recorded answer");
        let list = voices_of(200, &body).expect("voices");
        assert_eq!(list.voices.len(), 3, "the voice with no voice_id is skipped");
        let emma = &list.voices[0];
        assert_eq!(
            (emma.voice_id.as_str(), emma.name.as_str(), emma.description.as_str()),
            ("56bWURjYFHyYyVf490Dp", "Emma", "Warm and clear, for long talks.")
        );
        assert_eq!(emma.preview_url, "https://storage.googleapis.com/test-previews/emma.mp3");
        // No description: the labels; no preview: empty.
        assert_eq!(
            list.voices[1].description, "american, young, calm",
            "the labels in the order of their names"
        );
        assert_eq!(list.voices[2].preview_url, "");
        // A 200 with no voices is an empty list, not a refusal.
        for body in [&br#"{"voices": []}"#[..], br#"{"voices": null}"#, b"{}", b"[]"] {
            assert_eq!(voices_of(200, body).expect("an empty list").voices, []);
        }
        for (status, body) in [
            (401, &br#"{"detail":{"status":"missing_permissions"}}"#[..]),
            (500, b"[]"),
            (200, b"not json"),
        ] {
            let error = voices_of(status, body).expect_err("refused");
            assert_eq!(
                (error.code, error.message),
                (
                    ErrorCode::ToolFailed,
                    format!("ElevenLabs refused to list the voices (HTTP {status}).")
                )
            );
        }
    }

    #[test]
    fn e1001_a_query_value_is_percent_encoded() {
        assert_eq!(query_value("agent_01-x.y~z"), "agent_01-x.y~z");
        assert_eq!(query_value("a&b=c#d%"), "a%26b%3Dc%23d%25");
    }

    #[tokio::test]
    async fn e3508_elevenlabs_uses_headers_for_signing_and_speech_eligibility() -> Result<(), Box<dyn std::error::Error>> {
        use crate::voice_providers::requests::e3508::{Reply, serve};

        let (_dir, paths) = voice_pool().await?;
        let file = paths.voice_file();
        let keys = crate::vault::keys_for_voice_file(&file, KEY).await?;
        let first = keys[0].expose();
        let signed = r#"{"signed_url":"wss://example.test/talk"}"#;
        let replies = [(first, Reply::Held(429)), (KEY, Reply::Complete(200, signed))];
        let address = serve("xi-api-key", &replies, async |api| talk_address(&file, &api, true).await).await??;
        assert_eq!(address, "wss://example.test/talk");
        let voices = r#"{"voices":[{"voice_id":"sample","name":"Sample"}]}"#;
        let replies = [
            (first, Reply::Held(401)),
            (KEY, Reply::Complete(400, "")),
            (KEY, Reply::Complete(200, voices)),
        ];
        let list = serve("xi-api-key", &replies, async |api| voices_at(&file, &api, true, true).await).await??;
        assert_eq!(list.voices[0].name, "Sample");
        Ok(())
    }

    // A real loopback request reads the Vault beside this host's voice file.
    async fn voice_pool() -> Result<(tempfile::TempDir, Paths), EngineError> {
        crate::helpers::blocking(|| {
            let dir = tempfile::tempdir().map_err(|error| EngineError::internal("make test folder", error))?;
            let paths = Paths::new(dir.path());
            set_voice_key(&paths, &local(), &set(KEY, "test-agent"))?;
            let vault = json!({
                "keys": [],
                "pools": [{
                    "provider_id": "elevenlabs", "endpoint": "", "primary_name": "Primary",
                    "order": ["second", "primary"],
                    "backups": [{"key_id": "second", "name": "Second", "value": "stand-in", "set_ms": 1}]
                }]
            });
            write_state_file(&paths, &paths.vault_file(), vault.to_string().as_bytes())?;
            Ok((dir, paths))
        })
        .await
    }

    /// The loopback server records aliases only. No reply simulates losing the connection after a request.
    async fn voice_replies<T>(
        replies: Vec<Option<(u16, &'static str)>>,
        run: impl AsyncFnOnce(String) -> T,
    ) -> Result<(T, Vec<&'static str>), Box<dyn std::error::Error>> {
        use tokio::io::AsyncBufReadExt;
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
        let api = format!("http://{}", listener.local_addr()?);
        let (stop, mut end) = tokio::sync::oneshot::channel::<()>();
        let server = tokio::spawn(async move {
            let mut seen = Vec::new();
            let mut replies = replies.into_iter();
            loop {
                let (mut stream, _) = tokio::select! {
                    _ = &mut end => break,
                    result = listener.accept() => result?,
                };
                let mut lines = tokio::io::BufReader::new(&mut stream).lines();
                let mut alias = "missing";
                while let Some(line) = lines.next_line().await? {
                    if line.is_empty() {
                        break;
                    }
                    if let Some((name, value)) = line.split_once(':')
                        && name.eq_ignore_ascii_case("xi-api-key")
                    {
                        alias = match value.trim() {
                            KEY => "primary",
                            "stand-in" => "second",
                            _ => "other",
                        };
                    }
                }
                seen.push(alias);
                if let Some((status, body)) = replies.next().flatten() {
                    let response = format!(
                        "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                        body.len()
                    );
                    stream.write_all(response.as_bytes()).await?;
                }
            }
            Ok::<_, std::io::Error>(seen)
        });
        let result = run(api).await;
        drop(stop);
        Ok((result, server.await??))
    }

    async fn speech_engine() -> Result<(tempfile::TempDir, Engine), Box<dyn std::error::Error>> {
        let (dir, paths) = voice_pool().await?;
        let file = paths.store();
        let store = tokio::task::spawn_blocking(move || bastion_store::Store::open(&file, crate::engine::now_ms())).await??;
        let store = std::sync::Arc::new(Mutex::new(store));
        let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
        options.store = Some(store.clone());
        let engine = Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry: bastion_term::registry::Registry::load(options).await?,
            tools: Err(EngineError::not_found("no tools")),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await?;
        Ok((dir, engine))
    }

    async fn discover(engine: &Engine) -> Result<(), Box<dyn std::error::Error>> {
        let speak = Some((400, ""));
        let list = Some((200, r#"{"voices":[{"voice_id":"sample"}]}"#));
        let (answer, seen) = voice_replies(vec![speak, Some((403, "")), speak, list], async |api| {
            engine.set_talk_setup(crate::talk::TalkSetup {
                api,
                loopback: true,
                ..Default::default()
            });
            engine.all_voices().await
        })
        .await?;
        assert_eq!(seen, ["second", "second", "primary", "primary"]);
        assert_eq!(answer?.voices[0].voice_id, "elevenlabs:sample");
        Ok(())
    }

    async fn speak_with(
        engine: &Engine,
        voice: &'static str,
        replies: Vec<Option<(u16, &'static str)>>,
    ) -> Result<(bool, Vec<&'static str>), Box<dyn std::error::Error>> {
        use crate::voice_providers::{requests::Keys, voice_setup};
        let engine = engine.clone();
        let keys = crate::helpers::blocking(move || {
            let now = engine.voice_providers_now();
            let setup = voice_setup(voice, &now).ok_or_else(|| EngineError::invalid("missing voice"))?;
            Keys::for_voice(&engine, &now, &setup)
        })
        .await?;
        let waits = HttpWaits {
            connect: VOICE_START_TIMEOUT,
            answer: VOICE_START_TIMEOUT,
        };
        voice_replies(replies, async |api| {
            keys.stream(&format!("{api}/speech"), "xi-api-key", KEY, Vec::new(), waits, true)
                .await
                .is_ok()
        })
        .await
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3191_private_voice_prefers_its_listing_account_only_on_its_engine() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, engine) = speech_engine().await?;
        let (_other_dir, other) = speech_engine().await?;
        discover(&engine).await?;
        let voice = "elevenlabs:sample";
        let ok = Some((200, "sound"));
        assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["primary"]));
        assert_eq!(speak_with(&engine, "elevenlabs:other", vec![ok]).await?, (true, vec!["second"]));
        assert_eq!(speak_with(&other, voice, vec![ok]).await?, (true, vec!["second"]));
        assert_eq!(
            speak_with(&engine, voice, vec![Some((429, "")), ok]).await?,
            (true, vec!["primary", "second"])
        );
        for refusal in [None, Some((404, "")), Some((500, ""))] {
            assert_eq!(speak_with(&engine, voice, vec![refusal, ok]).await?, (false, vec!["primary"]));
        }
        // A failed refresh does not replace a validated list. A successful empty list does.
        for (body, expected) in [("bad JSON", "primary"), (r#"{"voices":[]}"#, "second")] {
            let (response, seen) = voice_replies(vec![Some((400, "")), Some((200, body))], async |api| {
                engine.set_talk_setup(crate::talk::TalkSetup {
                    api,
                    loopback: true,
                    ..Default::default()
                });
                engine.speech_voices().await
            })
            .await?;
            assert_eq!(seen, ["second", "second"]);
            assert_eq!(response.is_ok(), expected == "second");
            assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec![expected]));
        }
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e3191_new_priority_or_key_supersedes_the_private_voice_preference() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, engine) = speech_engine().await?;
        let voice = "elevenlabs:sample";
        let ok = Some((200, "sound"));
        let file = engine.paths().vault_file();
        let mut vault: Value = serde_json::from_slice(&tokio::fs::read(&file).await?)?;
        let backup = json!({"key_id":"third", "name":"Third", "value":bastion_protocol::ids::new_id(), "set_ms":1});
        vault["pools"][0]["backups"].as_array_mut().ok_or("missing backups")?.push(backup);
        vault["pools"][0]["order"] = json!(["second", "primary", "third"]);
        tokio::fs::write(&file, serde_json::to_vec(&vault)?).await?;
        discover(&engine).await?;
        let refused = Some((401, ""));
        assert_eq!(
            speak_with(&engine, voice, vec![refused, refused, ok]).await?,
            (true, vec!["primary", "second", "other"])
        );
        vault["pools"][0]["order"] = json!(["third", "second", "primary"]);
        tokio::fs::write(&file, serde_json::to_vec(&vault)?).await?;
        assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["other"]));
        vault["pools"][0]["order"] = json!(["second", "primary", "third"]);
        vault["pools"][0]["backups"][0]["value"] = json!(bastion_protocol::ids::new_id());
        tokio::fs::write(&file, serde_json::to_vec(&vault)?).await?;
        assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["other"]));
        tokio::fs::remove_file(&file).await?;
        assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["primary"]));
        Ok(())
    }

    // Let the owner edit the Vault after the old GET arrives but before its body is sent.
    async fn e4068_held_list(
        engine: &Engine,
        edit: impl AsyncFnOnce() -> Result<(), Box<dyn std::error::Error>>,
    ) -> Result<(), Box<dyn std::error::Error>> {
        use tokio::io::AsyncBufReadExt;
        use tokio::net::{TcpListener, TcpStream};

        async fn receive(listener: &TcpListener) -> std::io::Result<TcpStream> {
            let (mut socket, _) = listener.accept().await?;
            let mut lines = tokio::io::BufReader::new(&mut socket).lines();
            while let Some(line) = lines.next_line().await? {
                if line.is_empty() {
                    break;
                }
            }
            Ok(socket)
        }

        let listener = TcpListener::bind("127.0.0.1:0").await?;
        engine.set_talk_setup(crate::talk::TalkSetup {
            api: format!("http://{}", listener.local_addr()?),
            loopback: true,
            ..Default::default()
        });
        let server = async {
            let mut probe = receive(&listener).await?;
            probe
                .write_all(b"HTTP/1.1 400 X\r\ncontent-length: 0\r\nconnection: close\r\n\r\n")
                .await?;
            let mut request = receive(&listener).await?;
            edit().await?;
            let body = r#"{"voices":[{"voice_id":"older"}]}"#;
            let reply = format!(
                "HTTP/1.1 200 OK\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                body.len()
            );
            request.write_all(reply.as_bytes()).await?;
            Ok::<_, Box<dyn std::error::Error>>(())
        };
        let old = async { Ok::<_, Box<dyn std::error::Error>>(engine.speech_voices().await?) };
        let (list, ()) = tokio::try_join!(old, server)?;
        assert_eq!(list.voices[0].voice_id, "older");
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4068_old_priority_reply_preserves_the_new_private_voice_owner() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, engine) = speech_engine().await?;
        let order = |first: &str, second: &str| pb::ChangeVaultPool {
            provider_id: crate::voice_providers::ELEVENLABS_ID.into(),
            action: Some(pb::change_vault_pool::Action::Order(pb::VaultKeyOrder {
                previous_ids: vec![second.into(), first.into()],
                key_ids: vec![first.into(), second.into()],
            })),
            ..Default::default()
        };
        engine.change_vault_pool(order("primary", "second")).await?;
        let voice = "elevenlabs:sample";
        let ok = Some((200, "sound"));
        e4068_held_list(&engine, async || {
            engine.change_vault_pool(order("second", "primary")).await?;
            discover(&engine).await?;
            assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["primary"]));
            Ok(())
        })
        .await?;
        assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["primary"]));
        let (failure, seen) = voice_replies(vec![Some((400, "")), Some((500, ""))], async |api| {
            engine.set_talk_setup(crate::talk::TalkSetup {
                api,
                loopback: true,
                ..Default::default()
            });
            engine.speech_voices().await
        })
        .await?;
        assert!(failure.is_err());
        assert_eq!(seen, ["second", "second"]);
        assert_eq!(speak_with(&engine, voice, vec![ok]).await?, (true, vec!["primary"]));
        assert_eq!(speak_with(&engine, "elevenlabs:older", vec![ok]).await?, (true, vec!["second"]));
        Ok(())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e4068_removed_key_cannot_repopulate_the_cache() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, engine) = speech_engine().await?;
        e4068_held_list(&engine, async || {
            engine
                .change_vault_pool(pb::ChangeVaultPool {
                    provider_id: crate::voice_providers::ELEVENLABS_ID.into(),
                    action: Some(pb::change_vault_pool::Action::RemoveId("second".into())),
                    ..Default::default()
                })
                .await?;
            Ok(())
        })
        .await?;
        assert!(lock(&engine.inner.speech_voices).is_none());
        Ok(())
    }

    #[tokio::test]
    async fn e3123_signed_address_uses_vault_order_and_stops_at_success() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        let signed = Some((200, r#"{"signed_url":"wss://example.test/talk"}"#));
        let (session, seen) = voice_replies(vec![Some((401, "no")), signed], async |api| {
            start_voice_at(&paths.voice_file(), &format!("{api}{SIGNED_PATH}"), true).await
        })
        .await?;
        assert_eq!(seen, ["second", "primary"]);
        assert_eq!(session?.signed_url, "wss://example.test/talk");

        let (address, seen) = voice_replies(vec![signed], async |api| talk_address(&paths.voice_file(), &api, true).await).await?;
        assert_eq!(address?, "wss://example.test/talk");
        assert_eq!(seen, ["second"]);
        Ok(())
    }

    #[tokio::test]
    async fn e3123_credits_list_and_summary_fall_back_only_on_refusal() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        let file = paths.voice_file();
        let quota = r#"{"character_count":10,"character_limit":100}"#;
        let (credit, seen) = voice_replies(vec![Some((403, "")), Some((200, quota))], async |api| {
            credits(&file, &api, true).await
        })
        .await?;
        assert_eq!(credit, Some((90, 100)));
        assert_eq!(seen, ["second", "primary"]);
        let list = r#"{"voices":[{"voice_id":"sample","name":"Sample"}]}"#;
        let (response, seen) = voice_replies(vec![Some((402, "")), Some((200, list))], async |api| {
            get_with_key(&file, |_| format!("{api}/v2/voices"), MCP_MESSAGE_MAX_BYTES, true).await
        })
        .await?;
        let response = response?;
        assert_eq!(voices_of(response.status, &response.body)?.voices.len(), 1);
        assert_eq!(seen, ["second", "primary"]);
        let text = r#"{"status":"done","analysis":{"call_summary_title":"Title","transcript_summary":"Summary"}}"#;
        let (summary, seen) = voice_replies(vec![Some((429, "")), Some((200, text))], async |api| {
            conversation_summary(&file, &api, true, "sample").await
        })
        .await?;
        assert_eq!(summary?, Some(("Title".into(), "Summary".into())));
        assert_eq!(seen, ["second", "primary"]);
        Ok(())
    }

    #[tokio::test]
    async fn e3123_uncertain_or_unrelated_errors_do_not_rotate_and_exhaustion_is_private() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        for reply in [None, Some((200, "bad JSON")), Some((500, "stand-in"))] {
            let (response, seen) = voice_replies(vec![reply], async |api| talk_address(&paths.voice_file(), &api, true).await).await?;
            assert!(response.is_err());
            assert_eq!(seen, ["second"]);
        }
        let (answer, seen) = voice_replies(vec![Some((401, "stand-in")), Some((403, KEY))], async |api| {
            talk_address(&paths.voice_file(), &api, true).await
        })
        .await?;
        assert_eq!(seen, ["second", "primary"]);
        assert!(matches!(answer, Err(error) if error.message == "ElevenLabs refused the voice key (HTTP 403)."));
        Ok(())
    }
    #[tokio::test]
    async fn e3154_fallback_account_owns_credits_and_summary() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        let file = paths.voice_file();
        let signed = Some((200, r#"{"signed_url":"wss://example.test/talk"}"#));
        let (opened, seen) = voice_replies(vec![Some((429, "")), signed], async |api| open_address(&file, &api, true).await).await?;
        assert_eq!(seen, ["second", "primary"]);
        let (_, owner) = opened?;

        let quota = r#"{"character_count":10,"character_limit":100}"#;
        let (balance, seen) = voice_replies(vec![Some((200, quota))], async |api| {
            account_credits(&file, &api, true, Some(owner)).await
        })
        .await?;
        assert_eq!(seen, ["primary"]);
        assert_eq!(balance, Some((90, 100)));

        let text = r#"{"status":"done","analysis":{"call_summary_title":"Title","transcript_summary":"Summary"}}"#;
        let (summary, seen) = voice_replies(vec![Some((200, text))], async |api| {
            summary_for(&file, &api, true, "sample", Some(owner)).await
        })
        .await?;
        assert_eq!(seen, ["primary"]);
        assert_eq!(summary?, Some(("Title".into(), "Summary".into())));
        Ok(())
    }

    #[tokio::test]
    async fn e3154_only_the_winning_key_survives_reorder_and_never_its_replacement() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        let file = paths.voice_file();
        let signed = Some((200, r#"{"signed_url":"wss://example.test/talk"}"#));
        let (opened, seen) = voice_replies(vec![signed], async |api| open_address(&file, &api, true).await).await?;
        assert_eq!(seen, ["second"]);
        let (_, owner) = opened?;

        let vault_file = paths.vault_file();
        let mut vault: Value = serde_json::from_slice(&tokio::fs::read(&vault_file).await?)?;
        vault["pools"][0]["order"] = json!(["primary", "second"]);
        tokio::fs::write(&vault_file, serde_json::to_vec(&vault)?).await?;
        let (refused, seen) = voice_replies(vec![Some((403, ""))], async |api| {
            summary_for(&file, &api, true, "sample", Some(owner)).await
        })
        .await?;
        assert_eq!(seen, ["second"]);
        assert!(refused.is_err());
        tokio::fs::remove_file(&vault_file).await?;
        let (balance, seen) = voice_replies(Vec::new(), async |api| account_credits(&file, &api, true, Some(owner)).await).await?;
        assert!(balance.is_none());
        assert!(seen.is_empty());
        Ok(())
    }

    #[tokio::test]
    async fn e3123_cli_refusal_precedes_duplicate_check() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        crate::helpers::blocking(move || {
            let backup = set("stand-in", "agent");
            let result = set_voice_key(&paths, &cli(), &backup);
            assert!(matches!(result, Err(error) if error.code == ErrorCode::FailedPrecondition && error.message == KEY_IS_SET));
            let result = set_voice_key(&paths, &local(), &backup);
            assert!(matches!(result, Err(error) if error.code == ErrorCode::AlreadyExists));
            set_voice_key(&paths, &local(), &set("", ""))?;
            assert!(!paths.voice_file().exists());
            Ok(())
        })
        .await?;
        Ok(())
    }

    #[tokio::test]
    async fn e3123_provider_voices_require_speech_and_listing_on_the_same_key() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        let file = paths.voice_file();
        let speak = Some((400, ""));
        let list = Some((200, r#"{"voices":[{"voice_id":"sample","name":"Sample"}]}"#));
        for (replies, expected) in [
            (vec![Some((401, "")), speak, list], vec!["second", "primary", "primary"]),
            (
                vec![speak, Some((429, "")), speak, list],
                vec!["second", "second", "primary", "primary"],
            ),
            (vec![speak, list], vec!["second", "second"]),
        ] {
            let (answer, seen) = voice_replies(replies, async |api| voices_at(&file, &api, true, true).await).await?;
            assert_eq!(seen, expected);
            assert_eq!(answer?.voices[0].name, "Sample");
        }
        let (standalone, seen) = voice_replies(vec![list], async |api| voices_at(&file, &api, true, false).await).await?;
        assert_eq!(seen, ["second"]);
        assert_eq!(standalone?.voices[0].name, "Sample");
        Ok(())
    }

    #[tokio::test]
    async fn e3123_voice_discovery_stops_on_uncertain_errors_and_keeps_bodies_private() -> Result<(), Box<dyn std::error::Error>> {
        let (_dir, paths) = voice_pool().await?;
        let file = paths.voice_file();
        let speak = Some((400, ""));
        for replies in [
            vec![None],
            vec![Some((500, KEY))],
            vec![speak, None],
            vec![speak, Some((500, KEY))],
            vec![speak, Some((200, KEY))],
        ] {
            let expected = vec!["second"; replies.len()];
            let (answer, seen) = voice_replies(replies, async |api| voices_at(&file, &api, true, true).await).await?;
            assert_eq!(seen, expected);
            assert!(answer.is_err_and(|error| !error.message.contains(KEY)));
        }
        Ok(())
    }
}
