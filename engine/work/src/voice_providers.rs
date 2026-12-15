//! Part 23 (CONTRACTS-23.md 1.2). The providers of the voice agent: their
//! keys, checked when they are set, what the host found with them, and the
//! choices that they give each slot (ears, brain, voice).
//!
//! The keys are in `state/voice-providers.json`, mode 0600, never in a log or
//! an answer: an answer gives the key masked as the Vault masks one.
//! ElevenLabs keeps its key in its row of the Vault (`state/voice.json`), and
//! Claude Code needs none.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};
use std::time::Instant;

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use bastion_agent::codex::side::CodexModel;
use bastion_agent::decode::AgentKind;
mod azure_models;
pub(crate) mod requests;
pub(crate) use azure_models::refresh as refresh_azure_models;
use bastion_core::EngineError;
use bastion_core::limits::{MODEL_LIST_FRESH, VOICE_AZURE_WAIT, VOICE_BRAIN_START_WAIT, VOICE_DEFAULT_AZURE_VOICE};
use bastion_net::azure_speech::{self, SpeechKey, SpeechSite};
use bastion_net::mcp_http::HttpWaits;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use requests::Keys;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use tokio::sync::Mutex as AsyncMutex;

use crate::dictate::{BatchSetup, DictationSetup};
use crate::engine::{Engine, now_ms};
use crate::voice_agents::{AcpModel, opencode_owner_servers, probe_acp_models};
use crate::voice_chat::ChatSetup;
use crate::voice_local::EarsSetup;
use crate::voice_out::{OPENROUTER, VoiceSetup};

pub(crate) const AZURE: &str = "azure";
pub(crate) const OPENROUTER_ID: &str = "openrouter";
pub(crate) const ELEVENLABS_ID: &str = "elevenlabs";
pub(crate) const CLAUDE_ID: &str = "claude";
pub(crate) const CODEX_ID: &str = "codex";
pub(crate) const OPENCODE_ID: &str = "opencode";
pub(crate) const ANTIGRAVITY_ID: &str = "antigravity";

/// The name of the owner's Vault key of Azure Speech before the providers
/// (30 Nov 2026): `<region>:<key>`. Read while no Azure provider is set.
pub(crate) const LEGACY_AZURE_KEY: &str = "Azure Speech";

/// The brains of Claude Code on the owner's plan, with what was measured on
/// 27 Nov 2026 (`docs/TODO.md` 74.8).
const CLAUDE_BRAINS: [(&str, &str, &str); 3] = [
    ("claude-haiku-5-5", "Haiku 5.5", "first words in about 1 s"),
    ("claude-sonnet-5-5", "Sonnet 5.5", "first words in about 2.5 s"),
    ("claude-opus-5-5", "Opus 5.5", "first words in about 2.5 s"),
];

/// The brains of OpenRouter that call tools, with what was measured.
const OPENROUTER_BRAINS: [(&str, &str, &str); 6] = [
    (
        "anthropic/claude-haiku-5.5",
        "Claude Haiku 5.5",
        "first words in about 2.4 s, pay per use",
    ),
    ("anthropic/claude-sonnet-5.5", "Claude Sonnet 5.5", "pay per use"),
    ("openai/gpt-6-luna", "GPT-6 Luna", "first words in about 1.7 s, pay per use"),
    (
        "google/gemini-3.8-flash",
        "Gemini 3.8 Flash",
        "first words in about 3.9 s, pay per use",
    ),
    ("deepseek/deepseek-v4.1-flash", "DeepSeek V4.1 Flash", "pay per use"),
    ("moonshotai/kimi-k2.6", "Kimi K2.6", "pay per use"),
];

/// Google's voice of OpenRouter, and its 30 voices (each checked on 30 Nov 2026).
const GEMINI_TTS: &str = "google/gemini-3.8-flash-lite-tts";
const GEMINI_VOICES: [&str; 30] = [
    "Achernar",
    "Achird",
    "Algenib",
    "Algieba",
    "Alnilam",
    "Aoede",
    "Autonoe",
    "Callirrhoe",
    "Charon",
    "Despina",
    "Enceladus",
    "Erinome",
    "Fenrir",
    "Gacrux",
    "Iapetus",
    "Kore",
    "Laomedeia",
    "Leda",
    "Orus",
    "Puck",
    "Pulcherrima",
    "Rasalgethi",
    "Sadachbia",
    "Sadaltager",
    "Schedar",
    "Sulafat",
    "Umbriel",
    "Vindemiatrix",
    "Zephyr",
    "Zubenelgenubi",
];

/// Models of an Azure deployment that are no chat model.
const NOT_CHAT: [&str; 9] = [
    "image",
    "dall",
    "whisper",
    "tts",
    "embedding",
    "sora",
    "transcribe",
    "realtime",
    "audio",
];

/// The answer of the model of a brain is capped: a voice turn is short.
const ANSWER_TOKENS: u32 = 600;

/// `state/voice-providers.json`.
#[derive(Default, Serialize, Deserialize)]
struct ProvidersFile {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    azure: Option<AzureProvider>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    openrouter: Option<KeyProvider>,
    /// Azure was removed: the legacy Vault key is not read any more.
    #[serde(default)]
    legacy_off: bool,
}

#[derive(Clone, Serialize, Deserialize, PartialEq)]
pub(crate) struct AzureProvider {
    /// Such as `https://blendai-east-us-2.cognitiveservices.azure.com`. Empty
    /// for the legacy key, which knows its region only.
    pub endpoint: String,
    pub key: String,
    pub region: String,
    #[serde(default)]
    pub deployments: Vec<Deployment>,
    #[serde(default)]
    set_ms: i64,
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Debug)]
pub(crate) struct Deployment {
    pub name: String,
    pub model: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct KeyProvider {
    key: String,
    #[serde(default)]
    set_ms: i64,
}

/// The providers as a talk uses them.
pub(crate) struct Providers {
    pub azure: Option<AzureProvider>,
    pub openrouter: Option<String>,
    pub elevenlabs: Option<String>,
}

/// Models discovered from installed CLI agent brains (Codex, OpenCode, Antigravity).
#[derive(Clone, Default)]
pub(crate) struct AgentBrains {
    pub codex: Vec<CodexModel>,
    pub opencode: Vec<AcpModel>,
    pub antigravity: Vec<AcpModel>,
}

/// Freshness cache for CLI agent model probes on the host.
#[derive(Default)]
pub(crate) struct AgentBrainCache {
    codex: Mutex<Option<(Instant, Vec<CodexModel>)>>,
    codex_lock: AsyncMutex<()>,
    acp: Mutex<HashMap<String, (Instant, Vec<AcpModel>)>>,
    acp_locks: Mutex<HashMap<String, Arc<AsyncMutex<()>>>>,
}

fn http_waits() -> HttpWaits {
    HttpWaits {
        connect: VOICE_AZURE_WAIT,
        answer: VOICE_AZURE_WAIT,
    }
}

/// An endpoint as stored: `https://host`, with no path and no slash at its end.
pub(crate) fn normal_endpoint(endpoint: &str) -> Result<String, String> {
    let endpoint = endpoint.trim().trim_end_matches('/');
    if endpoint.contains(['@', '?', '#', '\\']) || endpoint.chars().any(char::is_control) {
        return Err("Use the Azure resource host without credentials, a query or a fragment.".into());
    }
    let endpoint = if endpoint.contains("://") {
        endpoint.to_string()
    } else {
        format!("https://{endpoint}")
    };
    let Some(host) = endpoint.strip_prefix("https://") else {
        return Err("The endpoint must start with https://.".to_string());
    };
    let host = host.split('/').next().unwrap_or("");
    let domain = match host.split_once(':') {
        Some((domain, port)) if port.parse::<u16>().is_ok() => domain,
        _ => host,
    };
    if !domain.contains('.') || !domain.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-')) {
        return Err("This is not the endpoint of an Azure resource.".to_string());
    }
    Ok(format!("https://{host}"))
}

pub(crate) fn stored_endpoint(endpoint: &str) -> bool {
    normal_endpoint(endpoint).is_ok_and(|normalized| normalized == endpoint)
}

/// Only the candidate may prove its own access. Discovery runs with the ordered keys after the save.
async fn check_azure(endpoint: &str, key: &str) -> Result<AzureProvider, String> {
    check_azure_at(normal_endpoint(endpoint)?, key, false).await
}

async fn check_azure_at(endpoint: String, key: &str, loopback: bool) -> Result<AzureProvider, String> {
    let headers = [("ocp-apim-subscription-key", key), ("content-length", "0")];
    let answer = requests::request(
        "POST",
        &format!("{endpoint}/sts/v1.0/issueToken"),
        &headers,
        Some(Vec::new()),
        16_384,
        http_waits(),
        loopback,
    )
    .await
    .map_err(|error| format!("Azure could not be reached at this endpoint ({error})."))?;
    match answer.status {
        200 => {}
        401 | 403 => return Err("Azure refused this key for this endpoint.".to_string()),
        404 => return Err("This endpoint has no speech service: use the endpoint of an Azure AI services or Speech resource.".to_string()),
        status => return Err(format!("Azure answered HTTP {status}.")),
    }
    let token = String::from_utf8_lossy(&answer.body).to_string();
    let region = token_region(&token).ok_or("Azure gave a token with no region.")?;
    Ok(AzureProvider {
        endpoint,
        key: key.to_string(),
        region,
        deployments: Vec::new(),
        set_ms: 0, // Assigned on commit under the Vault lock.
    })
}

/// The `region` claim of a token of Azure's token service.
fn token_region(token: &str) -> Option<String> {
    let payload = token.split('.').nth(1)?;
    let bytes = URL_SAFE_NO_PAD.decode(payload.trim_end_matches('=')).ok()?;
    let claims: Value = serde_json::from_slice(&bytes).ok()?;
    let region = claims.get("region")?.as_str()?;
    (!region.is_empty() && region.chars().all(|c| c.is_ascii_alphanumeric())).then(|| region.to_string())
}

/// Checks a key of OpenRouter with its own key endpoint.
async fn check_openrouter(key: &str) -> Result<(), String> {
    check_openrouter_at(OPENROUTER, key, false).await
}

async fn check_openrouter_at(api: &str, key: &str, loopback: bool) -> Result<(), String> {
    let auth = format!("Bearer {key}");
    let answer = requests::request(
        "GET",
        &format!("{api}/key"),
        &[("authorization", &auth)],
        None,
        100_000,
        http_waits(),
        loopback,
    )
    .await
    .map_err(|error| format!("OpenRouter could not be reached ({error})."))?;
    match answer.status {
        200 => Ok(()),
        401 | 403 => Err("OpenRouter refused this key.".to_string()),
        status => Err(format!("OpenRouter answered HTTP {status}.")),
    }
}

/// Whether the ElevenLabs key may speak: an empty text is refused for its
/// emptiness (400) by a key that may, and for the key (401) by one that may
/// not. No credit is used.
async fn elevenlabs_speaks(primary: &str, keys: &Keys) -> Result<(), String> {
    keys.attempt(primary, |key| elevenlabs_probe(key, crate::voice::API, false)).await
}

pub(crate) async fn elevenlabs_probe(key: &str, api: &str, loopback: bool) -> Result<(), (Option<u16>, String)> {
    let headers = [("xi-api-key", key), ("content-type", "application/json")];
    let url = format!("{api}/v1/text-to-speech/{}", bastion_core::limits::VOICE_DEFAULT_ID);
    let answer = requests::request(
        "POST",
        &url,
        &headers,
        Some(b"{\"text\":\"\"}".to_vec()),
        16_384,
        http_waits(),
        loopback,
    )
    .await
    .map_err(|error| (None, format!("ElevenLabs could not be reached ({error}).")))?;
    let reason = match answer.status {
        401 | 403 => "ElevenLabs refused its key. Check the key and its Text to Speech access.".to_string(),
        400 | 200 => return Ok(()),
        status => format!("ElevenLabs answered HTTP {status}."),
    };
    Err((Some(answer.status), reason))
}

type VaultPrimary = (&'static str, String, bastion_core::Secret, i64);

pub(crate) fn legacy_speech_enabled(paths: &bastion_core::Paths) -> bool {
    ProvidersFile::checked(paths).is_some_and(|file| file.azure.is_none() && !file.legacy_off)
}

pub(crate) fn vault_primaries(paths: &bastion_core::Paths) -> Vec<VaultPrimary> {
    checked_vault_primaries(paths).unwrap_or_default()
}

/// A failed read is not proof that a provider was removed.
pub(crate) fn checked_vault_primaries(paths: &bastion_core::Paths) -> Option<Vec<VaultPrimary>> {
    let file = ProvidersFile::checked(paths)?;
    let mut keys = Vec::new();
    if let Some(azure) = file.azure {
        keys.push((AZURE, azure.endpoint, bastion_core::Secret::new(azure.key), azure.set_ms));
    }
    if let Some(router) = file.openrouter {
        keys.push((OPENROUTER_ID, String::new(), bastion_core::Secret::new(router.key), router.set_ms));
    }
    Some(keys)
}

/// Only a provider check can prepare a replacement for the Vault to commit.
pub(crate) enum CheckedProvider {
    Azure(AzureProvider),
    OpenRouter(bastion_core::Secret),
}

pub(crate) async fn check_original(provider: &str, endpoint: &str, key: &str) -> Result<CheckedProvider, EngineError> {
    match provider {
        AZURE => check_azure(endpoint, key).await.map(CheckedProvider::Azure),
        OPENROUTER_ID => check_openrouter(key)
            .await
            .map(|()| CheckedProvider::OpenRouter(bastion_core::Secret::new(key.to_owned()))),
        _ => return Err(EngineError::invalid("Choose Azure or OpenRouter.")),
    }
    .map_err(EngineError::invalid)
}

impl CheckedProvider {
    pub(crate) fn write(self, _guard: &std::sync::MutexGuard<'_, ()>, paths: &bastion_core::Paths) -> Result<(), EngineError> {
        // Read again so that a concurrent save of the other service survives.
        let mut file = ProvidersFile::for_update(paths)?;
        let now = now_ms() as i64;
        match self {
            Self::Azure(mut azure) => {
                azure.set_ms = crate::vault::key_set_ms(now, file.azure.as_ref().map(|old| old.set_ms))?;
                if let Some(old) = &file.azure
                    && old.key != azure.key
                {
                    crate::vault::retire_labels(paths, AZURE, &old.key)?;
                }
                azure_models::retain_list(&mut azure, file.azure.take());
                file.azure = Some(azure);
            }
            Self::OpenRouter(key) => {
                let set_ms = crate::vault::key_set_ms(now, file.openrouter.as_ref().map(|old| old.set_ms))?;
                if let Some(old) = &file.openrouter
                    && old.key != key.expose()
                {
                    crate::vault::retire_labels(paths, OPENROUTER_ID, &old.key)?;
                }
                file.openrouter = Some(KeyProvider {
                    key: key.expose().to_owned(),
                    set_ms,
                });
            }
        }
        file.write(paths)
    }
}

pub(crate) async fn check_backup(provider: &str, endpoint: &str, value: &str) -> Result<(), EngineError> {
    match provider {
        AZURE => check_azure(endpoint, value).await.map(|_| ()),
        OPENROUTER_ID => check_openrouter(value).await,
        ELEVENLABS_ID => elevenlabs_speaks(value, &Keys::default()).await,
        _ => Ok(()),
    }
    .map_err(EngineError::invalid)
}

impl ProvidersFile {
    fn read(paths: &bastion_core::Paths) -> Self {
        // A missing file has defaults. An unreadable one may hold an Azure opt-out.
        Self::checked(paths).unwrap_or(Self {
            legacy_off: true,
            ..Self::default()
        })
    }

    fn checked(paths: &bastion_core::Paths) -> Option<Self> {
        let file = paths.voice_providers_file();
        match std::fs::read(&file) {
            Ok(bytes) => match serde_json::from_slice(&bytes) {
                Ok(file) => Some(file),
                Err(error) => {
                    // A serde error can contain the malformed value, including a key.
                    tracing::warn!(kind = ?error.classify(), "the voice providers do not parse: none is used");
                    None
                }
            },
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Some(Self::default()),
            Err(error) => {
                tracing::warn!(kind = ?error.kind(), "the voice providers cannot be read: none is used");
                None
            }
        }
    }

    // A replacement must preserve the other service and the legacy opt-out.
    fn for_update(paths: &bastion_core::Paths) -> Result<Self, EngineError> {
        Self::checked(paths).ok_or_else(|| {
            EngineError::new(
                ErrorCode::FailedPrecondition,
                "Could not read the voice providers file. No keys were changed.",
            )
        })
    }

    fn write(&self, paths: &bastion_core::Paths) -> Result<(), EngineError> {
        let file = paths.voice_providers_file();
        let text = serde_json::to_vec_pretty(self).map_err(|error| EngineError::internal("the voice providers", error))?;
        crate::helpers::write_atomic(&file, 0o600, &text)
            .map_err(|error| EngineError::internal(&format!("cannot write {}", file.display()), error))
    }
}

pub(crate) fn remove_provider_locked(
    _guard: &std::sync::MutexGuard<'_, ()>,
    paths: &bastion_core::Paths,
    provider_id: &str,
) -> Result<(), EngineError> {
    let mut file = ProvidersFile::for_update(paths)?;
    match provider_id {
        AZURE => {
            if let Some(old) = file.azure.take() {
                crate::vault::retire_labels(paths, AZURE, &old.key)?;
            }
            file.legacy_off = true;
        }
        OPENROUTER_ID => {
            if let Some(old) = file.openrouter.take() {
                crate::vault::retire_labels(paths, OPENROUTER_ID, &old.key)?;
            }
        }
        other => return Err(EngineError::invalid(format!("{other} has no key to remove here."))),
    }
    file.write(paths)
}

impl Engine {
    fn read_providers_file(&self) -> ProvidersFile {
        ProvidersFile::read(self.paths())
    }

    /// The providers that a talk can use now.
    pub(crate) fn voice_providers_now(&self) -> Providers {
        let file = self.read_providers_file();
        let azure = file.azure.or_else(|| {
            // The legacy Vault key, `<region>:<key>`, until Azure is set or removed here.
            if file.legacy_off {
                return None;
            }
            let value = self.vault_value_named(LEGACY_AZURE_KEY)?;
            let (region, key) = value.expose().trim().split_once(':')?;
            (!region.is_empty() && region.chars().all(|c| c.is_ascii_alphanumeric()) && crate::voice::is_token(key)).then(|| {
                AzureProvider {
                    endpoint: String::new(),
                    key: key.to_string(),
                    region: region.to_string(),
                    deployments: Vec::new(),
                    set_ms: 0,
                }
            })
        });
        Providers {
            azure,
            openrouter: file.openrouter.map(|provider| provider.key),
            elevenlabs: crate::voice::elevenlabs_key(self.paths()),
        }
    }

    /// `list_voice_providers` (1.2).
    pub(crate) async fn list_voice_providers(&self) -> Result<pb::VoiceProviders, EngineError> {
        let engine = self.clone();
        let (now, eleven_keys) = crate::helpers::blocking(move || {
            let now = engine.voice_providers_now();
            let keys = now.elevenlabs.as_ref().map(|_| Keys::for_provider(&engine, &now, ELEVENLABS_ID));
            Ok((now, keys))
        })
        .await?;
        let mut providers = Vec::new();
        let azure = now.azure.as_ref();
        providers.push(pb::VoiceProvider {
            provider_id: AZURE.to_string(),
            name: "Microsoft Azure".to_string(),
            gives: "Ears, voices, and the models you deployed".to_string(),
            needs_endpoint: true,
            endpoint: azure
                .filter(|azure| stored_endpoint(&azure.endpoint))
                .map(|azure| azure.endpoint.clone())
                .unwrap_or_default(),
            masked: azure.map(|azure| crate::vault::masked_text(&azure.key)).unwrap_or_default(),
            found: azure
                .map(|azure| {
                    let models = match azure.deployments.len() {
                        0 => "no chat model deployed".to_string(),
                        1 => "1 chat model deployed".to_string(),
                        n => format!("{n} chat models deployed"),
                    };
                    match azure.endpoint.is_empty() {
                        true => format!("Speech in {}. Add the endpoint to use its models too.", azure.region),
                        false => format!("Speech in {}, {models}.", azure.region),
                    }
                })
                .unwrap_or_default(),
            help_url: "https://portal.azure.com/#view/Microsoft_Azure_ProjectOxford/CognitiveServicesHub/~/AIServices".to_string(),
            built_in: false,
        });
        providers.push(pb::VoiceProvider {
            provider_id: OPENROUTER_ID.to_string(),
            name: "OpenRouter".to_string(),
            gives: "Brains (any model) and Google's voices".to_string(),
            needs_endpoint: false,
            endpoint: String::new(),
            masked: now.openrouter.as_deref().map(crate::vault::masked_text).unwrap_or_default(),
            found: match now.openrouter.is_some() {
                true => format!("{} brains and {} voices.", OPENROUTER_BRAINS.len(), GEMINI_VOICES.len()),
                false => String::new(),
            },
            help_url: "https://openrouter.ai/settings/keys".to_string(),
            built_in: false,
        });
        let eleven = match (now.elevenlabs.as_deref(), eleven_keys) {
            (_, Some(Err(error))) => {
                tracing::warn!(%error, "the ElevenLabs keys could not be read");
                "Could not read the ElevenLabs keys. Refresh the Vault.".to_string()
            }
            (Some(key), Some(Ok(keys))) => match elevenlabs_speaks(key, &keys).await {
                Ok(()) => "Its voices, with the key of its row of the Vault.".to_string(),
                Err(why) => why,
            },
            _ => "Set the ElevenLabs key in its row of the Vault.".to_string(),
        };
        providers.push(pb::VoiceProvider {
            provider_id: ELEVENLABS_ID.to_string(),
            name: "ElevenLabs".to_string(),
            gives: "Voices".to_string(),
            needs_endpoint: false,
            endpoint: String::new(),
            masked: String::new(),
            found: eleven,
            help_url: "https://elevenlabs.io/app/developers/api-keys".to_string(),
            built_in: true,
        });
        let (claude, codex_ok, opencode_ok, antigravity_ok, claude_accts, codex_accts) = tokio::join!(
            self.claude_installed(),
            self.agent_installed(CODEX_ID),
            self.agent_installed(OPENCODE_ID),
            self.agent_installed(ANTIGRAVITY_ID),
            self.host_accounts_async(AgentKind::Claude),
            self.host_accounts_async(AgentKind::Codex),
        );
        providers.push(pb::VoiceProvider {
            provider_id: CLAUDE_ID.to_string(),
            name: "Claude Code".to_string(),
            gives: "Brains, on your Claude plan".to_string(),
            needs_endpoint: false,
            endpoint: String::new(),
            masked: String::new(),
            found: match (claude, claude_accts.len()) {
                (true, n) if n > 1 => format!("Installed on this server Mac ({n} accounts). No key needed."),
                (true, _) => "Installed on this server Mac. No key needed.".to_string(),
                (false, _) => "Not installed on this server Mac.".to_string(),
            },
            help_url: String::new(),
            built_in: true,
        });
        providers.push(pb::VoiceProvider {
            provider_id: CODEX_ID.to_string(),
            name: "Codex".to_string(),
            gives: "Brains, on your ChatGPT plan".to_string(),
            needs_endpoint: false,
            endpoint: String::new(),
            masked: String::new(),
            found: match (codex_ok, codex_accts.len()) {
                (true, n) if n > 1 => format!("Installed on this server Mac ({n} accounts). No key needed."),
                (true, _) => "Installed on this server Mac. No key needed.".to_string(),
                (false, _) => "Not installed on this server Mac.".to_string(),
            },
            help_url: String::new(),
            built_in: true,
        });
        providers.push(pb::VoiceProvider {
            provider_id: OPENCODE_ID.to_string(),
            name: "OpenCode".to_string(),
            gives: "Brains, via your OpenCode providers".to_string(),
            needs_endpoint: false,
            endpoint: String::new(),
            masked: String::new(),
            found: match opencode_ok {
                true => "Installed on this server Mac. No key needed.".to_string(),
                false => "Not installed on this server Mac.".to_string(),
            },
            help_url: String::new(),
            built_in: true,
        });
        providers.push(pb::VoiceProvider {
            provider_id: ANTIGRAVITY_ID.to_string(),
            name: "Antigravity".to_string(),
            gives: "Brains, on your Google plan".to_string(),
            needs_endpoint: false,
            endpoint: String::new(),
            masked: String::new(),
            found: match antigravity_ok {
                true => "Installed on this server Mac. No key needed.".to_string(),
                false => "Not installed on this server Mac.".to_string(),
            },
            help_url: String::new(),
            built_in: true,
        });
        Ok(pb::VoiceProviders { providers })
    }

    async fn claude_installed(&self) -> bool {
        let paths = self.paths().clone();
        tokio::task::spawn_blocking(move || crate::chats::claude_program(&paths))
            .await
            .map(|program| program.is_ok())
            .unwrap_or(false)
    }

    async fn agent_installed(&self, agent_id: &str) -> bool {
        let id = agent_id.to_string();
        let Ok(Some(entry)) = self.store_blocking(move |e| e.store(|s| s.agent(&id))).await else {
            return false;
        };
        self.agent_program(&entry).await.ok().flatten().is_some()
    }

    async fn host_accounts_async(&self, kind: AgentKind) -> Vec<String> {
        self.store_blocking(move |e| Ok(e.host_accounts(kind)))
            .await
            .unwrap_or_else(|_| vec!["a".to_string()])
    }

    /// Reads the last cached CLI agent brain lists synchronously without spawning.
    pub(crate) fn cached_agent_brains(&self) -> AgentBrains {
        let cache = &self.inner.voice_agents;
        let codex = crate::helpers::lock(&cache.codex)
            .as_ref()
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
            .map(|(_, models)| models.clone())
            .unwrap_or_default();
        let acp = crate::helpers::lock(&cache.acp);
        let opencode = acp
            .get(OPENCODE_ID)
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
            .map(|(_, models)| models.clone())
            .unwrap_or_default();
        let antigravity = acp
            .get(ANTIGRAVITY_ID)
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
            .map(|(_, models)| models.clone())
            .unwrap_or_default();
        AgentBrains {
            codex,
            opencode,
            antigravity,
        }
    }

    /// Discovers models from installed Codex, OpenCode and Antigravity binaries
    /// in parallel, cached for `MODEL_LIST_FRESH`.
    pub(crate) async fn agent_brains(&self) -> AgentBrains {
        let entries = self
            .store_blocking(|e| e.store(|s| Ok((s.agent(CODEX_ID)?, s.agent(OPENCODE_ID)?, s.agent(ANTIGRAVITY_ID)?))))
            .await;
        let Ok((codex_entry, opencode_entry, antigravity_entry)) = entries else {
            return AgentBrains::default();
        };
        let (codex, opencode, antigravity) = tokio::join!(
            self.codex_voice_models(codex_entry),
            self.acp_voice_models(opencode_entry, "opencode"),
            self.acp_voice_models(antigravity_entry, "antigravity"),
        );
        AgentBrains {
            codex,
            opencode,
            antigravity,
        }
    }

    async fn codex_voice_models(&self, entry: Option<pb::Agent>) -> Vec<CodexModel> {
        let Some(agent) = entry else {
            return Vec::new();
        };
        let cache = &self.inner.voice_agents;
        if let Some((_, models)) = crate::helpers::lock(&cache.codex)
            .as_ref()
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
        {
            return models.clone();
        }
        if self.agent_program(&agent).await.ok().flatten().is_none() {
            return Vec::new();
        }
        let _guard = cache.codex_lock.lock().await;
        if let Some((_, models)) = crate::helpers::lock(&cache.codex)
            .as_ref()
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
        {
            return models.clone();
        }
        let accounts = self.host_accounts_async(AgentKind::Codex).await;
        let account = accounts.first().map(String::as_str).unwrap_or("a");
        match tokio::time::timeout(VOICE_BRAIN_START_WAIT, self.codex_models(&agent, account)).await {
            Ok(Ok((models, _))) => {
                *crate::helpers::lock(&cache.codex) = Some((Instant::now(), models.clone()));
                models
            }
            Ok(Err(cause)) => {
                tracing::debug!(%cause, "codex voice models could not be listed");
                Vec::new()
            }
            Err(_) => {
                tracing::debug!("codex voice models probe timed out");
                Vec::new()
            }
        }
    }

    async fn acp_voice_models(&self, entry: Option<pb::Agent>, flavor: &str) -> Vec<AcpModel> {
        let Some(agent) = entry else {
            return Vec::new();
        };
        let cache = &self.inner.voice_agents;
        if let Some((_, models)) = crate::helpers::lock(&cache.acp)
            .get(&agent.agent_id)
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
        {
            return models.clone();
        }
        let Ok(Some(program)) = self.agent_program(&agent).await else {
            return Vec::new();
        };
        let mutex = {
            let mut locks = crate::helpers::lock(&cache.acp_locks);
            locks
                .entry(agent.agent_id.clone())
                .or_insert_with(|| Arc::new(AsyncMutex::new(())))
                .clone()
        };
        let _guard = mutex.lock().await;
        if let Some((_, models)) = crate::helpers::lock(&cache.acp)
            .get(&agent.agent_id)
            .filter(|(at, _)| at.elapsed() < MODEL_LIST_FRESH)
        {
            return models.clone();
        }
        let owner_servers = if flavor == "opencode" {
            let home = self.inner.options.home.clone();
            tokio::task::spawn_blocking(move || opencode_owner_servers(&home))
                .await
                .unwrap_or_default()
        } else {
            Vec::new()
        };
        let probe_dir = self.paths().state().join("probe").join(format!("voice-{flavor}-{}", new_id()));
        let rest: Vec<String> = agent.command.iter().skip(1).cloned().collect();
        let probed = probe_acp_models(&program, &rest, flavor, &probe_dir, &owner_servers, VOICE_BRAIN_START_WAIT).await;
        let cleanup_dir = probe_dir.clone();
        let _ = crate::helpers::blocking(move || {
            crate::helpers::remove_any(&cleanup_dir).map_err(|error| EngineError::internal("removing ACP probe folder", error))
        })
        .await;
        match probed {
            Ok(models) => {
                crate::helpers::lock(&cache.acp).insert(agent.agent_id.clone(), (Instant::now(), models.clone()));
                models
            }
            Err(cause) => {
                tracing::debug!(%cause, flavor, "ACP voice models could not be listed");
                Vec::new()
            }
        }
    }

    /// `set_voice_provider` (1.2): the key is checked with the provider first.
    pub(crate) async fn set_voice_provider(&self, set: pb::SetVoiceProvider) -> Result<pb::VoiceProviders, EngineError> {
        crate::vault::save_provider(self.paths(), set, None).await?;
        self.list_voice_providers().await
    }

    /// `remove_voice_provider` (1.2).
    pub(crate) async fn remove_voice_provider(&self, provider_id: &str) -> Result<pb::VoiceProviders, EngineError> {
        let engine = self.clone();
        let provider_id = provider_id.to_owned();
        crate::helpers::blocking(move || {
            // This file holds both providers. Serialize its read-modify-write with saves.
            remove_provider_locked(&crate::vault::lock(), engine.paths(), &provider_id)
        })
        .await?;
        self.list_voice_providers().await
    }

    /// The voices of every provider with a key, in the order of the menu:
    /// Azure, then Google's through OpenRouter, then ElevenLabs.
    pub(crate) async fn all_voices(&self) -> Result<pb::VoiceList, EngineError> {
        let engine = self.clone();
        let (now, azure_keys) = crate::helpers::blocking(move || {
            let now = engine.voice_providers_now();
            let azure = now.azure.as_ref().and_then(|_| match Keys::for_provider(&engine, &now, AZURE) {
                Ok(keys) => Some(keys),
                Err(error) => {
                    tracing::warn!(%error, "the Azure keys could not be read");
                    None
                }
            });
            Ok((now, azure))
        })
        .await?;
        let mut voices = Vec::new();
        if let (Some(azure), Some(azure_keys)) = (now.azure.as_ref(), azure_keys) {
            match azure_keys
                .attempt(&azure.key, |value| async move {
                    let key = SpeechKey {
                        key: value.to_owned(),
                        region: azure.region.clone(),
                    };
                    azure_speech::voices(&SpeechSite::azure(&azure.region), &key, VOICE_AZURE_WAIT)
                        .await
                        .map_err(|error| (error.status, error))
                })
                .await
            {
                Ok(listed) => voices.extend(azure_voices(&listed)),
                Err(error) => tracing::warn!(%error, "the voices of Azure could not be listed"),
            }
        }
        if now.openrouter.is_some() {
            voices.extend(GEMINI_VOICES.iter().map(|name| pb::Voice {
                voice_id: format!("{OPENROUTER_ID}:{GEMINI_TTS}:{name}"),
                name: (*name).to_string(),
                description: "Gemini 3.8 Flash Lite".to_string(),
                preview_url: String::new(),
                group: "Google, through OpenRouter".to_string(),
                note: "starts in about 1.5 s, English and French".to_string(),
            }));
        }
        if now.elevenlabs.is_some() {
            match self.speech_voices().await {
                Ok(list) => voices.extend(list.voices.into_iter().map(|voice| pb::Voice {
                    voice_id: format!("{ELEVENLABS_ID}:{}", voice.voice_id),
                    group: "ElevenLabs".to_string(),
                    note: "starts in about 0.5 s".to_string(),
                    ..voice
                })),
                Err(error) => tracing::warn!(%error, "the voices of ElevenLabs could not be listed"),
            }
        }
        Ok(pb::VoiceList { voices })
    }

    /// `preview_voice` (1.2): a few seconds of the voice.
    pub(crate) async fn preview_voice(&self, voice_id: &str) -> Result<pb::VoicePreview, EngineError> {
        let engine = self.clone();
        let requested = voice_id.to_owned();
        let (setup, keys) = crate::helpers::blocking(move || {
            let now = engine.voice_providers_now();
            let setup = voice_setup(&requested, &now).ok_or_else(|| EngineError::invalid("No provider with a key speaks this voice."))?;
            let keys = Keys::for_voice(&engine, &now, &setup)?;
            Ok((setup, keys))
        })
        .await?;
        let name = voice_id.rsplit([':', '-']).next().unwrap_or("Bastion");
        let french = voice_id.contains("fr-FR");
        let text = match french {
            true => "Bonjour. Réfléchissons à voix haute, et je retiens vos idées.".to_string(),
            false => format!("Hi, I'm {name}. Let's think out loud, and I'll keep your ideas."),
        };
        let pcm = crate::voice_out::preview(setup, text, keys).await.map_err(|cause| {
            tracing::warn!(cause, "a preview of a voice failed");
            EngineError::new(
                ErrorCode::ToolFailed,
                format!("The voice did not speak: {}", bastion_core::text::head(&cause, 160)),
            )
        })?;
        Ok(pb::VoicePreview { pcm })
    }
}

/// The voice of `voice_id`, with the providers of now. None: no provider
/// of now speaks it.
pub(crate) fn voice_setup(voice_id: &str, now: &Providers) -> Option<VoiceSetup> {
    if let Some(rest) = voice_id.strip_prefix(&format!("{OPENROUTER_ID}:")) {
        let (model, voice) = rest.rsplit_once(':')?;
        // Only the voices that the menu offers: the key is never used for another path.
        if model != GEMINI_TTS || !GEMINI_VOICES.contains(&voice) {
            return None;
        }
        return Some(VoiceSetup::OpenRouter {
            key: now.openrouter.clone()?,
            model: model.to_string(),
            voice: voice.to_string(),
        });
    }
    if let Some(voice) = voice_id.strip_prefix(&format!("{ELEVENLABS_ID}:")) {
        // A voice of ElevenLabs is letters and digits: it goes in the path of a request.
        if voice.is_empty() || voice.len() > 64 || !voice.chars().all(|c| c.is_ascii_alphanumeric()) {
            return None;
        }
        return Some(VoiceSetup::ElevenLabs {
            key: now.elevenlabs.clone()?,
            voice: voice.to_string(),
        });
    }
    let name = voice_id.strip_prefix(&format!("{AZURE}:")).unwrap_or(voice_id);
    let azure = now.azure.as_ref()?;
    is_azure_voice(name).then(|| VoiceSetup::Azure {
        site: SpeechSite::azure(&azure.region),
        key: SpeechKey {
            key: azure.key.clone(),
            region: azure.region.clone(),
        },
        voice: name.to_string(),
    })
}

/// An Azure voice name, such as `en-US-Iris:MAI-Voice-2.1-Flash`.
pub(crate) fn is_azure_voice(voice_id: &str) -> bool {
    let bytes = voice_id.as_bytes();
    bytes.len() > 6
        && bytes.len() <= 100
        && bytes[2] == b'-'
        && bytes[5] == b'-'
        && voice_id.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | ':' | '.'))
}

/// The voices of Azure for the menu: MAI-Voice 2.1 Flash and the HD ones, in
/// English and French, the fast ones first.
fn azure_voices(listed: &[Value]) -> Vec<pb::Voice> {
    let mut voices = Vec::new();
    for voice in listed {
        let (Some(name), Some(locale)) = (
            voice.get("ShortName").and_then(Value::as_str),
            voice.get("Locale").and_then(Value::as_str),
        ) else {
            continue;
        };
        if locale != "en-US" && locale != "fr-FR" {
            continue;
        }
        let (kind, note) = match name {
            name if name.ends_with(":MAI-Voice-2.1-Flash") => ("MAI-Voice 2.1 Flash", "starts in about 0.5 s"),
            name if name.ends_with(":DragonHDLatestNeural") => ("HD", "starts in about 0.5 s, richer"),
            _ => continue,
        };
        let short = name.split(':').next().and_then(|head| head.get(6..)).unwrap_or(name);
        let gender = voice.get("Gender").and_then(Value::as_str).unwrap_or("");
        let language = if locale == "fr-FR" { "French" } else { "English" };
        voices.push(pb::Voice {
            voice_id: format!("{AZURE}:{name}"),
            name: format!("{short} ({language})"),
            description: format!("{kind}, {gender}").trim_end_matches(", ").to_string(),
            preview_url: String::new(),
            group: "Microsoft Azure".to_string(),
            note: note.to_string(),
        });
    }
    voices.sort_by_key(|voice| (!voice.description.starts_with("MAI"), voice.name.contains("French")));
    voices
}

/// The brains that the providers of now give, in the order of the menu.
#[cfg(test)]
pub(crate) fn brain_choices(now: &Providers) -> Vec<pb::VoiceChoice> {
    brain_choices_with(now, &AgentBrains::default())
}

/// The brains of all providers and installed CLI agents (`Claude`, `Codex`,
/// `OpenCode`, `Antigravity`, `OpenRouter`, `Azure`), in menu order.
pub(crate) fn brain_choices_with(now: &Providers, agents: &AgentBrains) -> Vec<pb::VoiceChoice> {
    let choice = |id: String, label: &str, group: &str, note: &str| pb::VoiceChoice {
        id,
        label: label.to_string(),
        group: group.to_string(),
        note: note.to_string(),
    };
    let mut choices: Vec<pb::VoiceChoice> = CLAUDE_BRAINS
        .iter()
        .map(|(id, label, note)| choice((*id).to_string(), label, "Claude Code, your plan", note))
        .collect();
    choices.extend(agents.codex.iter().map(|model| {
        let label = if model.name.is_empty() {
            model.id.as_str()
        } else {
            model.name.as_str()
        };
        choice(
            format!("{CODEX_ID}:{}", model.id),
            label,
            "Codex, your plan",
            "on your ChatGPT plan",
        )
    }));
    if !agents.opencode.is_empty() {
        let providers: HashSet<&str> = agents
            .opencode
            .iter()
            .filter_map(|model| model.id.split_once('/').map(|(p, _)| p))
            .collect();
        let multi = providers.len() > 1;
        let mut opencode: Vec<(&str, &AcpModel, String, String)> = agents
            .opencode
            .iter()
            .map(|model| {
                let (provider, rest) = model.id.split_once('/').unwrap_or(("", model.id.as_str()));
                let group = if multi && !provider.is_empty() {
                    format!("OpenCode · {provider}")
                } else {
                    "OpenCode".to_string()
                };
                let label = if model.name.is_empty() {
                    rest.to_string()
                } else {
                    model.name.clone()
                };
                (provider, model, group, label)
            })
            .collect();
        opencode.sort_by_key(|(provider, _, _, _)| (*provider == "openrouter", *provider));
        choices.extend(
            opencode
                .into_iter()
                .map(|(_, model, group, label)| choice(format!("{OPENCODE_ID}:{}", model.id), &label, &group, "via OpenCode")),
        );
    }
    choices.extend(agents.antigravity.iter().map(|model| {
        let label = if model.name.is_empty() {
            model.id.as_str()
        } else {
            model.name.as_str()
        };
        choice(
            format!("{ANTIGRAVITY_ID}:{}", model.id),
            label,
            "Antigravity, your plan",
            "on your Google plan",
        )
    }));
    if now.openrouter.is_some() {
        choices.extend(
            OPENROUTER_BRAINS
                .iter()
                .map(|(id, label, note)| choice(format!("{OPENROUTER_ID}:{id}"), label, "OpenRouter", note)),
        );
    }
    if let Some(azure) = now.azure.as_ref().filter(|azure| !azure.endpoint.is_empty()) {
        choices.extend(azure.deployments.iter().map(|deployment| {
            let note = if deployment.model.contains("gpt-oss") {
                "first words in about 0.9 s"
            } else {
                "pay per use"
            };
            choice(
                format!("{AZURE}:{}", deployment.name),
                &deployment.model,
                "Microsoft Azure, your deployments",
                note,
            )
        }));
    }
    choices
}

/// The ears that the providers of now give.
pub(crate) fn ears_choices(now: &Providers) -> Vec<pb::VoiceChoice> {
    match now.azure.is_some() {
        true => vec![pb::VoiceChoice {
            id: AZURE.to_string(),
            label: "Azure Speech".to_string(),
            group: "Microsoft Azure".to_string(),
            note: "English and French, found by itself, about $1 an hour".to_string(),
        }],
        false => Vec::new(),
    }
}

/// Part 28 (CONTRACTS-28.md 1): the models of OpenRouter that write the
/// words of a dictation once he is done: its id, its name, its note. Each
/// was measured on 2 Dec 2026 (`e2805`) with 9 s of English and French:
/// the time is from done to the words.
pub(crate) const OPENROUTER_DICTATION: [(&str, &str, &str); 6] = [
    (
        "microsoft/mai-transcribe-2",
        "MAI-Transcribe 2",
        "words when you stop, in about 0.7 s, $0.10 an hour",
    ),
    (
        "openai/gpt-transcribe",
        "GPT Transcribe",
        "words when you stop, in about 1.1 s, $0.27 an hour",
    ),
    (
        "mistralai/voxtral-small-transcribe-3-0",
        "Voxtral Small Transcribe 3",
        "words when you stop, in about 1.2 s, $0.24 an hour",
    ),
    (
        "elevenlabs/scribe-v2",
        "Scribe v2",
        "words when you stop, in about 0.9 s, $0.22 an hour",
    ),
    (
        "openai/gpt-4o-mini-transcribe",
        "GPT-4o mini Transcribe",
        "words when you stop, in about 0.9 s, $0.11 an hour",
    ),
    (
        "openai/whisper-large-v3-turbo",
        "Whisper Large v3 Turbo",
        "words when you stop, in about 1.5 s, $0.05 an hour",
    ),
];

/// The speech to text of a dictation that the providers of now give: Azure
/// Speech first, so that the default is the voice agent's own ears.
pub(crate) fn dictation_choices(now: &Providers) -> Vec<pb::VoiceChoice> {
    let mut choices = Vec::new();
    if now.azure.is_some() {
        choices.push(pb::VoiceChoice {
            id: AZURE.to_string(),
            label: "Azure Speech".to_string(),
            group: "Microsoft Azure".to_string(),
            note: "words as you speak, English and French, about $1 an hour".to_string(),
        });
    }
    if now.openrouter.is_some() {
        choices.extend(OPENROUTER_DICTATION.iter().map(|(id, label, note)| pb::VoiceChoice {
            id: format!("{OPENROUTER_ID}:{id}"),
            label: (*label).to_string(),
            group: "OpenRouter".to_string(),
            note: (*note).to_string(),
        }));
    }
    choices
}

/// How a dictation of `choice` runs with the providers of now; `None` for
/// a choice that no provider gives.
pub(crate) fn dictation_setup(choice: &str, now: &Providers, languages: &[&str]) -> Option<DictationSetup> {
    if choice == AZURE {
        let azure = now.azure.as_ref()?;
        return Some(DictationSetup::Live(EarsSetup {
            site: SpeechSite::azure(&azure.region),
            key: SpeechKey {
                key: azure.key.clone(),
                region: azure.region.clone(),
            },
            languages: languages.iter().map(ToString::to_string).collect(),
        }));
    }
    let model = choice.strip_prefix(&format!("{OPENROUTER_ID}:"))?;
    let key = now.openrouter.as_ref()?;
    OPENROUTER_DICTATION.iter().any(|(id, _, _)| *id == model).then(|| {
        DictationSetup::Batch(BatchSetup {
            url: format!("{OPENROUTER}/audio/transcriptions"),
            auth: ("authorization".to_string(), format!("Bearer {key}")),
            model: model.to_string(),
            provider: "OpenRouter",
            loopback: false,
        })
    })
}

/// How the brain of `brain` is asked, with the providers of now: `None` for
/// Claude Code (the model is the ID) and for a brain no provider gives.
pub(crate) fn chat_setup(brain: &str, now: &Providers) -> Option<ChatSetup> {
    if let Some(model) = brain.strip_prefix(&format!("{OPENROUTER_ID}:")) {
        let key = now.openrouter.as_ref()?;
        let mut extra = Map::new();
        extra.insert("max_tokens".to_string(), json!(ANSWER_TOKENS));
        extra.insert("reasoning".to_string(), json!({"effort": "low", "exclude": true}));
        return Some(ChatSetup {
            url: format!("{OPENROUTER}/chat/completions"),
            auth: ("authorization".to_string(), key.to_owned()),
            keys: Keys::default(),
            model: model.to_string(),
            extra,
        });
    }
    let name = brain.strip_prefix(&format!("{AZURE}:"))?;
    let azure = now.azure.as_ref().filter(|azure| !azure.endpoint.is_empty())?;
    let deployment = azure.deployments.iter().find(|deployment| deployment.name == name)?;
    let mut extra = Map::new();
    extra.insert("max_completion_tokens".to_string(), json!(ANSWER_TOKENS));
    if deployment.model.contains("gpt-oss") {
        extra.insert("reasoning_effort".to_string(), json!("low"));
    }
    Some(ChatSetup {
        url: format!("{}/openai/v1/chat/completions", azure.endpoint),
        auth: ("api-key".to_string(), azure.key.clone()),
        keys: Keys::default(),
        model: name.to_string(),
        extra,
    })
}

/// The voice a talk uses when the stored one is not spoken by any provider
/// of now: Iris of Azure, else the first voice of the menu.
pub(crate) fn default_voice(now: &Providers) -> Option<String> {
    if now.azure.is_some() {
        return Some(format!("{AZURE}:{VOICE_DEFAULT_AZURE_VOICE}"));
    }
    now.openrouter.as_ref().map(|_| format!("{OPENROUTER_ID}:{GEMINI_TTS}:Kore"))
}

#[cfg(test)]
mod e3877 {
    use super::requests::e3508::{Reply, serve};
    use super::*;

    #[tokio::test]
    async fn e3877_each_check_uses_one_key_and_preserves_a_refusal_with_an_unfinished_body() -> Result<(), Box<dyn std::error::Error>> {
        let key = new_id();
        let auth = format!("Bearer {key}");
        for status in [401, 402, 403, 429] {
            let azure = serve("ocp-apim-subscription-key", &[(&key, Reply::Held(status))], async |base| {
                check_azure_at(base, &key, true).await
            })
            .await?;
            let router = serve("authorization", &[(&auth, Reply::Held(status))], async |base| {
                check_openrouter_at(&base, &key, true).await
            })
            .await?;
            if matches!(status, 401 | 403) {
                assert_eq!(azure.err().as_deref(), Some("Azure refused this key for this endpoint."));
                assert_eq!(router, Err("OpenRouter refused this key.".into()));
            } else {
                assert_eq!(azure.err(), Some(format!("Azure answered HTTP {status}.")));
                assert_eq!(router, Err(format!("OpenRouter answered HTTP {status}.")));
            }
        }
        Ok(())
    }

    #[tokio::test]
    async fn e3877_success_still_requires_a_complete_response_and_azure_region() -> Result<(), Box<dyn std::error::Error>> {
        let key = new_id();
        let auth = format!("Bearer {key}");
        let azure = serve("ocp-apim-subscription-key", &[(&key, Reply::Complete(200, "{}"))], async |base| {
            check_azure_at(base, &key, true).await
        })
        .await?;
        assert_eq!(azure.err().as_deref(), Some("Azure gave a token with no region."));
        let partial = serve("authorization", &[(&auth, Reply::Partial)], async |base| {
            check_openrouter_at(&base, &key, true).await
        })
        .await?;
        assert!(partial.is_err());
        serve("authorization", &[(&auth, Reply::Complete(200, "{}"))], async |base| {
            check_openrouter_at(&base, &key, true).await
        })
        .await??;
        Ok(())
    }
}

#[cfg(test)]
#[test]
fn e3152_azure_endpoint_never_contains_credentials_query_or_fragment() {
    let marker = new_id();
    for endpoint in [
        format!("https://user:{marker}@east.example.com"),
        format!("https://{marker}%40east.example.com"),
        format!("east.example.com?key={marker}"),
        format!("https://east.example.com/path#{marker}"),
    ] {
        assert!(normal_endpoint(&endpoint).is_err_and(|reason| !reason.contains(&marker)));
    }
    assert!(stored_endpoint("https://east.example.com:443"));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e2308_an_endpoint_is_stored_as_https_and_its_host() {
        assert_eq!(
            normal_endpoint(" https://blendai-east-us-2.cognitiveservices.azure.com/ ").as_deref(),
            Ok("https://blendai-east-us-2.cognitiveservices.azure.com")
        );
        assert_eq!(
            normal_endpoint("eastus2.api.cognitive.microsoft.com").as_deref(),
            Ok("https://eastus2.api.cognitive.microsoft.com")
        );
        assert!(normal_endpoint("http://example.com").is_err());
        assert!(normal_endpoint("not an endpoint").is_err());
    }

    #[test]
    fn e2308_the_region_comes_from_the_token() {
        let claims = URL_SAFE_NO_PAD.encode(br#"{"region":"eastus2","scope":["speechservices"]}"#);
        assert_eq!(token_region(&format!("head.{claims}.sign")).as_deref(), Some("eastus2"));
        assert_eq!(token_region("not a token"), None);
    }

    #[test]
    fn e2801_dictation_offers_azure_first_then_the_models_of_openrouter() {
        let none = Providers {
            azure: None,
            openrouter: None,
            elevenlabs: Some("test-eleven".into()),
        };
        assert!(dictation_choices(&none).is_empty(), "ElevenLabs alone gives no dictation");
        assert!(dictation_setup(AZURE, &none, &["en-US"]).is_none());
        let azure = AzureProvider {
            endpoint: String::new(),
            key: "test-key".into(),
            region: "eastus2".into(),
            deployments: Vec::new(),
            set_ms: 0,
        };
        let all = Providers {
            azure: Some(azure),
            openrouter: Some("test-openrouter".into()),
            elevenlabs: None,
        };
        let choices = dictation_choices(&all);
        assert_eq!(choices.len(), 1 + OPENROUTER_DICTATION.len());
        assert_eq!((choices[0].id.as_str(), choices[0].group.as_str()), (AZURE, "Microsoft Azure"));
        assert_eq!(choices[1].id, "openrouter:microsoft/mai-transcribe-2");
        assert!(
            choices[1..]
                .iter()
                .all(|choice| choice.group == "OpenRouter" && choice.note.starts_with("words when you stop"))
        );
        match dictation_setup(AZURE, &all, &["en-US", "fr-FR"]) {
            Some(DictationSetup::Live(ears)) => {
                assert_eq!(ears.languages, ["en-US", "fr-FR"]);
                assert_eq!(ears.key.region, "eastus2");
            }
            _ => panic!("Azure is live"),
        }
        match dictation_setup("openrouter:openai/gpt-transcribe", &all, &[]) {
            Some(DictationSetup::Batch(batch)) => {
                assert_eq!(batch.url, "https://openrouter.ai/api/v1/audio/transcriptions");
                assert_eq!(batch.auth, ("authorization".to_string(), "Bearer test-openrouter".to_string()));
                assert_eq!(
                    (batch.model.as_str(), batch.provider, batch.loopback),
                    ("openai/gpt-transcribe", "OpenRouter", false)
                );
            }
            _ => panic!("OpenRouter writes when done"),
        }
        // A model that is not offered, or a provider with no key, gives nothing.
        assert!(dictation_setup("openrouter:deepgram/nova-3", &all, &[]).is_none());
        let azure_only = Providers { openrouter: None, ..all };
        assert!(dictation_setup("openrouter:openai/gpt-transcribe", &azure_only, &[]).is_none());
        assert_eq!(dictation_choices(&azure_only).len(), 1);
    }

    #[test]
    fn e2308_each_slot_offers_what_its_providers_give() {
        let none = Providers {
            azure: None,
            openrouter: None,
            elevenlabs: None,
        };
        assert!(ears_choices(&none).is_empty());
        assert_eq!(brain_choices(&none).len(), CLAUDE_BRAINS.len(), "Claude Code needs no key");
        assert_eq!(default_voice(&none), None);
        let all = Providers {
            azure: Some(AzureProvider {
                endpoint: "https://example.cognitiveservices.azure.com".into(),
                key: "test-key".into(),
                region: "eastus2".into(),
                deployments: vec![Deployment {
                    name: "voice-gpt-oss".into(),
                    model: "gpt-oss-120b".into(),
                }],
                set_ms: 0,
            }),
            openrouter: Some("test-openrouter".into()),
            elevenlabs: None,
        };
        assert_eq!(ears_choices(&all)[0].id, AZURE);
        let brains = brain_choices(&all);
        assert!(brains.iter().any(|brain| brain.id == "openrouter:anthropic/claude-haiku-5.5"));
        assert!(
            brains
                .iter()
                .any(|brain| brain.id == "azure:voice-gpt-oss" && brain.group.contains("Azure"))
        );
        let azure = chat_setup("azure:voice-gpt-oss", &all).expect("an Azure brain");
        assert_eq!(azure.url, "https://example.cognitiveservices.azure.com/openai/v1/chat/completions");
        assert_eq!(azure.extra["reasoning_effort"], "low");
        assert!(chat_setup("claude-haiku-5-5", &all).is_none(), "Claude Code is no chat API");
        assert!(chat_setup("azure:not-deployed", &all).is_none());
        assert_eq!(default_voice(&all).as_deref(), Some("azure:en-US-Iris:MAI-Voice-2.1-Flash"));
    }

    #[test]
    fn e2308_a_voice_is_only_one_that_its_provider_offers() {
        let now = Providers {
            azure: None,
            openrouter: Some("test-openrouter".into()),
            elevenlabs: Some("test-eleven".into()),
        };
        assert!(voice_setup("openrouter:google/gemini-3.8-flash-lite-tts:Kore", &now).is_some());
        assert!(
            voice_setup("openrouter:openai/gpt-6-sol:Kore", &now).is_none(),
            "another model of OpenRouter"
        );
        assert!(voice_setup("openrouter:google/gemini-3.8-flash-lite-tts:Nobody", &now).is_none());
        assert!(voice_setup("elevenlabs:56bWURjYFHyYyVf490Dp", &now).is_some());
        assert!(voice_setup("elevenlabs:../../v1/user", &now).is_none(), "a path in the voice");
        assert!(voice_setup("en-US-Iris:MAI-Voice-2.1-Flash", &now).is_none(), "no Azure provider");
    }

    #[test]
    fn e2308_azure_voices_keep_mai_and_hd_in_english_and_french() {
        let listed = json!([
            {"ShortName": "en-US-Iris:MAI-Voice-2.1-Flash", "Locale": "en-US", "Gender": "Female"},
            {"ShortName": "fr-FR-Marc:MAI-Voice-2.1-Flash", "Locale": "fr-FR", "Gender": "Male"},
            {"ShortName": "en-US-Ava:DragonHDLatestNeural", "Locale": "en-US", "Gender": "Female"},
            {"ShortName": "en-US-JennyNeural", "Locale": "en-US", "Gender": "Female"},
            {"ShortName": "de-DE-Mia:MAI-Voice-2.1-Flash", "Locale": "de-DE", "Gender": "Female"}
        ]);
        let voices = azure_voices(listed.as_array().expect("a list"));
        let names: Vec<&str> = voices.iter().map(|voice| voice.name.as_str()).collect();
        assert_eq!(names, ["Iris (English)", "Marc (French)", "Ava (English)"]);
        assert_eq!(voices[0].voice_id, "azure:en-US-Iris:MAI-Voice-2.1-Flash");
    }

    #[test]
    fn e2309_brain_choices_with_orders_all_providers_and_groups_opencode() {
        let now = Providers {
            azure: Some(AzureProvider {
                endpoint: "https://example.cognitiveservices.azure.com".into(),
                key: "k".into(),
                region: "eastus2".into(),
                deployments: vec![Deployment {
                    name: "az-dep".into(),
                    model: "gpt-6-sol".into(),
                }],
                set_ms: 0,
            }),
            openrouter: Some("or-key".into()),
            elevenlabs: None,
        };
        let agents = AgentBrains {
            codex: vec![CodexModel {
                id: "gpt-5.6-luna".into(),
                name: "GPT-5.6-Luna".into(),
                is_default: true,
                efforts: vec!["low".into()],
            }],
            opencode: vec![
                AcpModel {
                    id: "openrouter/anthropic/claude-haiku-5.5".into(),
                    name: "Claude Haiku".into(),
                },
                AcpModel {
                    id: "openai/gpt-5.4-mini".into(),
                    name: "GPT-5.4 Mini".into(),
                },
                AcpModel {
                    id: "anthropic/claude-sonnet".into(),
                    name: "Claude Sonnet".into(),
                },
            ],
            antigravity: vec![AcpModel {
                id: "gemini-4-neon".into(),
                name: "Gemini 4 Neon".into(),
            }],
        };

        let choices = brain_choices_with(&now, &agents);
        let ids: Vec<&str> = choices.iter().map(|c| c.id.as_str()).collect();
        assert_eq!(
            ids,
            [
                "claude-haiku-5-5",
                "claude-sonnet-5-5",
                "claude-opus-5-5",
                "codex:gpt-5.6-luna",
                "opencode:anthropic/claude-sonnet",
                "opencode:openai/gpt-5.4-mini",
                "opencode:openrouter/anthropic/claude-haiku-5.5",
                "antigravity:gemini-4-neon",
                "openrouter:anthropic/claude-haiku-5.5",
                "openrouter:anthropic/claude-sonnet-5.5",
                "openrouter:openai/gpt-6-luna",
                "openrouter:google/gemini-3.8-flash",
                "openrouter:deepseek/deepseek-v4.1-flash",
                "openrouter:moonshotai/kimi-k2.6",
                "azure:az-dep",
            ]
        );
        let oc_groups: Vec<&str> = choices
            .iter()
            .filter(|c| c.id.starts_with("opencode:"))
            .map(|c| c.group.as_str())
            .collect();
        assert_eq!(oc_groups, ["OpenCode · anthropic", "OpenCode · openai", "OpenCode · openrouter"]);
    }
}
