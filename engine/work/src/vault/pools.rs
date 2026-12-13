use super::*;
use crate::voice_providers::{self, AZURE, OPENROUTER_ID};
use pb::change_vault_pool::Action;
use std::collections::HashSet;

const PRIMARY: &str = "primary";

/// The original stays in the file its provider owns. Only its alias and place are stored here.
#[derive(Serialize, Deserialize)]
pub(super) struct Pool {
    pub(super) provider_id: String,
    endpoint: String,
    primary_name: String,
    order: Vec<String>,
    backups: Vec<StoredKey>,
}

struct Primary {
    key: StoredKey,
    endpoint: String,
}

fn primaries(paths: &Paths, vault: &VaultFile) -> Result<Vec<Primary>, EngineError> {
    let mut rows = Vec::new();
    if let Some((value, set_ms)) = voice::vault_view(paths)? {
        rows.push(Primary {
            key: StoredKey {
                key_id: ELEVENLABS.into(),
                name: ELEVENLABS_NAME.into(),
                value,
                set_ms,
            },
            endpoint: String::new(),
        });
    }
    for (provider, endpoint, value, set_ms) in voice_providers::vault_primaries(paths) {
        let name = if provider == AZURE { "Microsoft Azure" } else { "OpenRouter" };
        rows.push(Primary {
            key: StoredKey {
                key_id: provider.into(),
                name: name.into(),
                value,
                set_ms,
            },
            endpoint,
        });
    }
    for owner in vault.keys.iter().filter(|key| is_owners(key)) {
        rows.push(Primary {
            key: StoredKey {
                key_id: owner.key_id.clone(),
                name: owner.name.clone(),
                value: Secret::new(owner.value.expose().to_owned()),
                set_ms: owner.set_ms,
            },
            endpoint: String::new(),
        });
    }
    Ok(rows)
}

pub(super) fn stored_count(vault: &VaultFile) -> usize {
    vault.keys.iter().filter(|key| is_owners(key)).count() + vault.pools.iter().map(|pool| pool.backups.len()).sum::<usize>()
}

fn selected<'a>(vault: &'a VaultFile, provider: &str, endpoint: &str) -> Option<&'a Pool> {
    vault.pools.iter().find(|p| p.provider_id == provider && p.endpoint == endpoint)
}

pub(super) fn check_primary(vault: &VaultFile, provider: &str, endpoint: &str, value: &str) -> Result<(), EngineError> {
    if selected(vault, provider, endpoint).is_some_and(|p| p.backups.iter().any(|key| key.value.expose() == value)) {
        return Err(EngineError::new(ErrorCode::AlreadyExists, "This key is already in the list."));
    }
    Ok(())
}

/// Keep the order and original consistent across a write to a separate provider file.
pub(crate) fn guard_primary(paths: &Paths, provider: &str, endpoint: &str, value: &str) -> Result<MutexGuard<'static, ()>, EngineError> {
    let guard = lock();
    match read(paths) {
        Ok(vault) => check_primary(&vault, provider, endpoint, value)?,
        // CONTRACTS-18 2.2 allows voice.json updates even when the Vault is unreadable.
        Err(cause) if provider == ELEVENLABS => tracing::warn!(%cause, "could not check ElevenLabs alternatives"),
        Err(cause) => return Err(cause),
    }
    Ok(guard)
}

impl Pool {
    fn new(provider_id: String, endpoint: String) -> Self {
        Self {
            provider_id,
            endpoint,
            primary_name: "Primary".into(),
            order: vec![PRIMARY.into()],
            backups: Vec::new(),
        }
    }

    fn entries<'a>(&'a self, primary: &'a StoredKey) -> impl Iterator<Item = (&'a str, &'a str, &'a StoredKey)> {
        self.order.iter().filter_map(move |id| {
            if id == PRIMARY {
                Some((PRIMARY, self.primary_name.as_str(), primary))
            } else {
                self.backups
                    .iter()
                    .find(|k| k.key_id == *id)
                    .map(|key| (id.as_str(), key.name.as_str(), key))
            }
        })
    }

    fn apply(&mut self, primary: &StoredKey, action: Action, full: bool) -> Result<(), EngineError> {
        match action {
            Action::Order(new) => {
                let existing: HashSet<_> = self.order.iter().collect();
                if self.order != new.previous_ids || existing.len() != new.key_ids.len() || existing != new.key_ids.iter().collect() {
                    return Err(EngineError::invalid("The keys have changed. Refresh the Vault and try again."));
                }
                self.order = new.key_ids;
            }
            Action::RemoveId(id) => {
                if id == PRIMARY {
                    return Err(EngineError::invalid("Remove the original key from its provider."));
                }
                let index = self
                    .backups
                    .iter()
                    .position(|k| k.key_id == id)
                    .ok_or_else(|| EngineError::not_found(NOT_IN_VAULT))?;
                self.backups.remove(index);
                self.order.retain(|other| other != &id);
            }
            Action::Save(save) => {
                let name = save.name.trim();
                let value = save.value.trim();
                if name.is_empty() {
                    return Err(EngineError::invalid(NO_NAME));
                }
                if name.len() > VAULT_NAME_MAX_BYTES {
                    return Err(EngineError::invalid(NAME_TOO_LONG));
                }
                if name.chars().any(char::is_control) {
                    return Err(EngineError::invalid("Use a single line for the name."));
                }
                if value.len() > VAULT_VALUE_MAX_BYTES {
                    return Err(EngineError::invalid(TOO_LONG));
                }
                if value.chars().any(char::is_control)
                    || (!value.is_empty()
                        && matches!(self.provider_id.as_str(), AZURE | OPENROUTER_ID | ELEVENLABS)
                        && !voice::is_token(value))
                {
                    return Err(EngineError::invalid(BAD_CHARACTER));
                }
                if is_owners(primary)
                    && primary.name.eq_ignore_ascii_case(voice_providers::LEGACY_AZURE_KEY)
                    && !value.is_empty()
                    && !value.split_once(':').is_some_and(|(region, key)| {
                        !region.is_empty()
                            && region.chars().all(|c| c.is_ascii_alphanumeric())
                            && primary.value.expose().split_once(':').is_some_and(|(target, _)| target == region)
                            && voice::is_token(key)
                    })
                {
                    return Err(EngineError::invalid("Use region:key with the original Azure Speech region."));
                }
                for (id, label, key) in self.entries(primary) {
                    if id == save.key_id {
                        continue;
                    }
                    if label.to_lowercase() == name.to_lowercase() {
                        return Err(EngineError::new(ErrorCode::AlreadyExists, NAME_TAKEN));
                    }
                    if !value.is_empty() && key.value.expose() == value {
                        return Err(EngineError::new(ErrorCode::AlreadyExists, "This key is already in the list."));
                    }
                }
                match save.key_id.as_str() {
                    "" => {
                        if value.is_empty() {
                            return Err(EngineError::invalid(EMPTY));
                        }
                        if full {
                            return Err(EngineError::new(ErrorCode::LimitExceeded, FULL));
                        }
                        let id = new_id();
                        self.backups.push(stored(&id, name, value));
                        self.order.push(id);
                    }
                    PRIMARY if value.is_empty() => self.primary_name = name.to_string(),
                    PRIMARY => return Err(EngineError::invalid("Replace the original key from its provider.")),
                    id => {
                        let key = self
                            .backups
                            .iter_mut()
                            .find(|k| k.key_id == id)
                            .ok_or_else(|| EngineError::not_found(NOT_IN_VAULT))?;
                        if value.is_empty() {
                            key.name = name.to_string();
                        } else {
                            *key = stored(id, name, value);
                        }
                    }
                }
            }
        }
        Ok(())
    }
}

pub(super) fn listed(paths: &Paths, vault: &VaultFile) -> Result<Vec<pb::VaultPool>, EngineError> {
    Ok(primaries(paths, vault)?
        .into_iter()
        .map(|Primary { key, endpoint }| {
            let default = Pool::new(key.key_id.clone(), endpoint.clone());
            let pool = selected(vault, &key.key_id, &endpoint).unwrap_or(&default);
            let keys = pool
                .entries(&key)
                .map(|(id, name, entry)| row(id, name, &key.name, Some((&entry.value, entry.set_ms)), id == PRIMARY))
                .collect();
            pb::VaultPool {
                provider_id: key.key_id,
                name: key.name,
                endpoint,
                keys,
            }
        })
        .collect())
}

fn change(paths: &Paths, update: pb::ChangeVaultPool, commit: bool) -> Result<pb::Vault, EngineError> {
    let _guard = lock();
    let mut vault = read(paths)?;
    let primary = primaries(paths, &vault)?
        .into_iter()
        .find(|p| p.key.key_id == update.provider_id && p.endpoint == update.endpoint)
        .ok_or_else(|| EngineError::not_found("This provider changed. Refresh the Vault and try again."))?;
    let full = stored_count(&vault) >= VAULT_KEYS_MAX;
    let action = update.action.ok_or_else(|| EngineError::invalid("Choose a key action."))?;
    let mut pool = match vault
        .pools
        .iter()
        .position(|p| p.provider_id == update.provider_id && p.endpoint == update.endpoint)
    {
        Some(i) => vault.pools.remove(i),
        None => Pool::new(update.provider_id, update.endpoint),
    };
    pool.apply(&primary.key, action, full)?;
    if !commit {
        return Ok(pb::Vault::default());
    }
    vault.pools.push(pool);
    write(paths, &vault)?;
    answer(paths, &vault)
}

impl Engine {
    pub(crate) async fn change_vault_pool(&self, update: pb::ChangeVaultPool) -> Result<pb::Vault, EngineError> {
        if let Some(Action::Save(save)) = &update.action
            && !save.value.trim().is_empty()
            && matches!(update.provider_id.as_str(), AZURE | OPENROUTER_ID | ELEVENLABS)
        {
            // Validate the resource against the host before connecting. Recheck under the write lock afterwards.
            let paths = self.paths().clone();
            let check = update.clone();
            blocking("check key", move || change(&paths, check, false)).await?;
            voice_providers::check_backup(&update.provider_id, &update.endpoint, save.value.trim()).await?;
        }
        let paths = self.paths().clone();
        blocking("change key order", move || change(&paths, update, true)).await
    }
}

/// A rejection before any response stream starts. Do not retry transport errors or accepted work.
pub(crate) fn key_refused(status: u16) -> bool {
    matches!(status, 401 | 402 | 403 | 429)
}

/// The first version stored Speech as a named Vault entry, with a region on each secret.
/// Never strip a region and forward the remaining key to a different resource.
pub(crate) fn legacy_speech_keys(paths: &Paths, region: &str, primary: &str) -> Result<Vec<Secret>, EngineError> {
    let _guard = lock();
    let vault = read(paths)?;
    if !voice::is_token(primary) {
        return Err(EngineError::invalid("Use region:key for the original Azure Speech key."));
    }
    let owner = vault
        .keys
        .iter()
        .find(|k| {
            is_owners(k)
                && k.name.eq_ignore_ascii_case(voice_providers::LEGACY_AZURE_KEY)
                && k.value.expose().split_once(':') == Some((region, primary))
        })
        .ok_or_else(|| EngineError::invalid("The Azure Speech key changed. Start again."))?;
    let Some(pool) = selected(&vault, &owner.key_id, "") else {
        return Ok(vec![Secret::new(primary.to_owned())]);
    };
    Ok(pool
        .entries(owner)
        .filter_map(|(_, _, entry)| {
            let (target, key) = entry.value.expose().split_once(':')?;
            (target == region && voice::is_token(key)).then(|| Secret::new(key.to_owned()))
        })
        .collect())
}

pub(crate) fn ordered_keys(paths: &Paths, provider: &str, endpoint: &str, primary: &str) -> Result<Vec<Secret>, EngineError> {
    let _guard = lock();
    let vault = read(paths)?;
    // A provider probe can outlive a settings edit. Never combine an obsolete
    // original (or a removed resource) with another snapshot's alternatives.
    let still_current = match provider {
        ELEVENLABS => voice::vault_view(paths)?.is_some_and(|(key, _)| key.expose() == primary),
        AZURE | OPENROUTER_ID => voice_providers::vault_primaries(paths)
            .iter()
            .any(|(id, target, key, _)| *id == provider && target == endpoint && key.expose() == primary),
        _ => false,
    };
    if !still_current {
        return Err(EngineError::invalid("The provider key changed. Start again."));
    }
    let original = stored(PRIMARY, "", primary);
    let Some(pool) = selected(&vault, provider, endpoint) else {
        return Ok(vec![original.value]);
    };
    let mut seen = HashSet::new();
    let keys: Vec<_> = pool
        .entries(&original)
        .filter_map(|(_, _, entry)| {
            let value = entry.value.expose();
            seen.insert(value).then(|| Secret::new(value.to_owned()))
        })
        .collect();
    if keys.is_empty() {
        return Err(EngineError::invalid("No key is available."));
    }
    Ok(keys)
}

pub(crate) async fn keys_for_voice_file(file: &Path, primary: &str) -> Result<Vec<Secret>, EngineError> {
    let Some(root) = file.parent().and_then(Path::parent) else {
        return Ok(vec![Secret::new(primary.to_owned())]);
    };
    let paths = Paths::new(root);
    if paths.voice_file() != file {
        return Ok(vec![Secret::new(primary.to_owned())]);
    }
    let primary = Secret::new(primary.to_owned());
    blocking("read voice keys", move || ordered_keys(&paths, ELEVENLABS, "", primary.expose())).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e3120_a_slow_probe_cannot_use_a_removed_or_replaced_original() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let marker = new_id();
        let other = new_id();
        let endpoint = "https://resource.example.com";
        let initial = serde_json::json!({
            "azure": {"endpoint": endpoint, "key": marker, "region": "test", "set_ms": 1},
            "openrouter": {"key": other, "set_ms": 1}
        });
        let file = paths.voice_providers_file();
        voice::write_state_file(&paths, &file, &serde_json::to_vec(&initial)?)?;
        assert_eq!(ordered_keys(&paths, AZURE, endpoint, &marker)?.len(), 1);
        assert!(ordered_keys(&paths, AZURE, "https://other.example.com", &marker).is_err());
        assert!(ordered_keys(&paths, OPENROUTER_ID, "", &marker).is_err());
        assert_eq!(ordered_keys(&paths, OPENROUTER_ID, "", &other)?.len(), 1);
        voice::write_state_file(&paths, &file, b"{}")?;
        assert!(ordered_keys(&paths, AZURE, endpoint, &marker).is_err());
        assert!(ordered_keys(&paths, OPENROUTER_ID, "", &other).is_err());
        Ok(())
    }

    #[test]
    fn e3120_legacy_speech_uses_only_the_original_region() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let marker = new_id();
        let next = new_id();
        let name = voice_providers::LEGACY_AZURE_KEY;
        let mut owner = stored(&id, name, &format!("region1:{marker}"));
        let mut pool = Pool::new(id.clone(), String::new());
        let add = |region: &str| {
            Action::Save(pb::SetVaultKey {
                key_id: String::new(),
                name: "Alternate".into(),
                value: format!("{region}:{next}"),
            })
        };
        assert!(pool.apply(&owner, add("other"), false).is_err());
        pool.apply(&owner, add("region1"), false)?;
        pool.order.reverse();
        write(
            &paths,
            &VaultFile {
                keys: vec![owner],
                pools: vec![pool],
            },
        )?;
        let keys = legacy_speech_keys(&paths, "region1", &marker)?;
        assert_eq!(keys.len(), 2);
        assert!(keys[0].expose() == next && keys[1].expose() == marker);
        let mut vault = read(&paths)?;
        owner = stored(&id, name, &format!("region2:{marker}"));
        vault.keys[0] = owner;
        write(&paths, &vault)?;
        assert!(legacy_speech_keys(&paths, "region1", &marker).is_err());
        let keys = legacy_speech_keys(&paths, "region2", &marker)?;
        assert_eq!(keys.len(), 1);
        assert!(keys[0].expose() == marker);
        for malformed in ["", "has spaces"] {
            vault.keys[0] = stored(&id, name, &format!("region1:{malformed}"));
            write(&paths, &vault)?;
            assert!(legacy_speech_keys(&paths, "region1", malformed).is_err());
        }
        Ok(())
    }
}
