use super::*;
use voice_providers::CheckedProvider;

/// A masked list cannot detect two values with the same suffix and timestamp.
/// Retain the actual values only for the lifetime of this check, never in the reply.
#[derive(PartialEq)]
struct Selection {
    active: Option<pb::VaultPool>,
    inactive: Vec<pb::VaultPool>,
    original: Option<Secret>,
    pools: Vec<Pool>,
}

fn read_selection(paths: &Paths, provider: &str, endpoint: &str, key: &str) -> Result<(Selection, VaultFile), EngineError> {
    let mut vault = parsed(paths)?.ok_or_else(|| EngineError::invalid("The Vault file is damaged."))?;
    let pools = vault.pools.iter().filter(|pool| pool.provider_id == provider).cloned().collect();
    let current = Primaries::read(paths, &mut vault);
    if current.unavailable.contains(provider) || vault.keys.iter().any(|entry| entry.key_id == provider) {
        return Err(selection_changed());
    }
    let mut resources = HashSet::new();
    for pool in vault.pools.iter().filter(|pool| pool.provider_id == provider) {
        let ids: HashSet<_> = pool.order.iter().map(String::as_str).collect();
        let mut keys = HashSet::new();
        let mut values = HashSet::new();
        if provider_name(provider, &pool.endpoint).is_none()
            || !resources.insert(&pool.endpoint)
            || ids.len() != pool.order.len()
            || ids.len() != pool.backups.len() + 1
            || !ids.contains(PRIMARY)
            || pool.backups.iter().any(|backup| {
                !bastion_protocol::ids::is_valid_id(&backup.key_id)
                    || !ids.contains(backup.key_id.as_str())
                    || !keys.insert(&backup.key_id)
                    || !voice::is_token(backup.value.expose())
                    || !values.insert(backup.value.expose())
            })
        {
            return Err(selection_changed());
        }
    }
    check_primary(&vault, provider, endpoint, key)?;
    let (active, inactive) = current.listed(&vault);
    let mut matches = active.into_iter().filter(|pool| pool.provider_id == provider);
    let active = matches.next();
    if matches.next().is_some() {
        return Err(selection_changed());
    }
    let original = active
        .as_ref()
        .and_then(|pool| current.original(provider, &pool.endpoint))
        .map(|row| row.value.clone());
    let inactive = inactive.into_iter().filter(|pool| pool.provider_id == provider).collect();
    Ok((
        Selection {
            active,
            inactive,
            original,
            pools,
        },
        vault,
    ))
}

pub(crate) async fn save_provider(
    paths: &Paths,
    set: pb::SetVoiceProvider,
    expected: Option<pb::ConfigureVoiceProvider>,
) -> Result<pb::Vault, EngineError> {
    let (vault, discovery) = save(paths, set, expected, voice_providers::check_original).await?;
    if let Some(endpoint) = discovery {
        voice_providers::refresh_azure_models(paths.clone(), endpoint).await;
    }
    Ok(vault)
}

async fn save(
    paths: &Paths,
    set: pb::SetVoiceProvider,
    expected: Option<pb::ConfigureVoiceProvider>,
    check: impl AsyncFnOnce(&str, &str, &str) -> Result<CheckedProvider, EngineError>,
) -> Result<(pb::Vault, Option<String>), EngineError> {
    let provider = set.provider_id;
    let key = Secret::new(set.key.trim().to_owned());
    if !voice::is_token(key.expose()) {
        return Err(EngineError::invalid("This key is empty or contains an invalid character."));
    }
    if key.expose().len() > VAULT_VALUE_MAX_BYTES {
        return Err(EngineError::invalid(TOO_LONG));
    }
    let endpoint = match provider.as_str() {
        AZURE => voice_providers::normal_endpoint(&set.endpoint).map_err(EngineError::invalid)?,
        OPENROUTER_ID if expected.is_none() || set.endpoint.is_empty() => String::new(),
        _ => return Err(EngineError::invalid("Choose Azure with its endpoint or OpenRouter without one.")),
    };
    let source = paths.clone();
    let (observed, provider, endpoint, key) = blocking("check provider selection", move || {
        let _guard = lock();
        let (before, _) = read_selection(&source, &provider, &endpoint, key.expose())?;
        if expected.is_some_and(|seen| seen.active != before.active || seen.inactive != before.inactive) {
            return Err(selection_changed());
        }
        Ok((before, provider, endpoint, key))
    })
    .await?;

    let checked = check(&provider, &endpoint, key.expose()).await.map_err(check_error);
    let source = paths.clone();
    blocking("save provider original", move || {
        let guard = lock();
        let (after, mut vault) = read_selection(&source, &provider, &endpoint, key.expose())?;
        if observed != after {
            return Err(selection_changed());
        }
        checked?.write(&guard, &source)?;
        let discovery = (provider == AZURE).then_some(endpoint);
        Ok((answer(&source, &mut vault)?, discovery))
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::error::Error;

    fn proposal() -> pb::SetVoiceProvider {
        pb::SetVoiceProvider {
            provider_id: OPENROUTER_ID.into(),
            key: new_id(),
            endpoint: String::new(),
        }
    }

    fn snapshot(paths: &Paths) -> Result<pb::ConfigureVoiceProvider, EngineError> {
        let reply = listed(paths)?;
        assert!(reply.checked_provider_edits);
        Ok(pb::ConfigureVoiceProvider {
            active: reply.pools.into_iter().find(|pool| pool.provider_id == OPENROUTER_ID),
            inactive: reply
                .inactive_pools
                .into_iter()
                .filter(|pool| pool.provider_id == OPENROUTER_ID)
                .collect(),
            settings: None,
        })
    }

    fn original(paths: &Paths, value: &str) -> Result<(), EngineError> {
        let settings = serde_json::json!({"openrouter": {"key": value, "set_ms": 1}});
        voice::write_state_file(paths, &paths.voice_providers_file(), settings.to_string().as_bytes())
    }

    fn backups() -> VaultFile {
        let mut pool = Pool::new(OPENROUTER_ID.into(), String::new());
        pool.primary_name = "Office".into();
        for label in ["Personal", "Team"] {
            let id = new_id();
            pool.backups.push(stored(&id, label, &new_id()));
            pool.order.insert(0, id);
        }
        VaultFile {
            keys: vec![],
            pools: vec![pool],
        }
    }

    async fn accept(_: &str, _: &str, value: &str) -> Result<CheckedProvider, EngineError> {
        Ok(CheckedProvider::OpenRouter(Secret::new(value.to_owned())))
    }

    #[test]
    fn e4203_a_provider_removal_waits_for_readable_labels() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        original(&paths, &new_id())?;
        let before = std::fs::read(paths.voice_providers_file())?;
        std::fs::create_dir(paths.vault_file())?;
        assert!(voice_providers::remove_provider_locked(&lock(), &paths, OPENROUTER_ID).is_err());
        assert!(std::fs::read(paths.voice_providers_file())? == before);
        Ok(())
    }

    #[test]
    fn e4203_a_provider_change_checks_labels_before_any_probe_and_keeps_retired_values_private() -> Result<(), Box<dyn Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let mut vault = backups();
        let old = new_id();
        vault.pools[0].backups[0].name = old.clone();
        write(&paths, &vault)?;
        original(&paths, &old)?;
        let seen = snapshot(&paths)?;
        let mut bad = proposal();
        bad.key = vault.pools[0].primary_name.clone();
        let mut probed = false;
        let result = runtime.block_on(save(&paths, bad, Some(seen.clone()), async |_, _, _| {
            probed = true;
            Err(EngineError::invalid("unexpected probe"))
        }));
        assert!(result.is_err() && !probed);
        let (after, _) = runtime.block_on(save(&paths, proposal(), Some(seen), accept))?;
        assert!(after.pools[0].keys.iter().all(|row| row.name != old));
        assert_eq!(listed(&paths)?, after);
        assert!(!read(&paths)?.labels().any(|label| label == old));
        Ok(())
    }

    #[test]
    fn e3796_reactivation_requires_the_complete_inactive_order_and_preserves_it() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let vault = backups();
        let pool = &vault.pools[0];
        let before = snapshot(&paths)?;
        write(&paths, &vault)?;
        let seen = snapshot(&paths)?;
        let mut reordered = seen.clone();
        reordered.inactive[0].keys.reverse();
        let mut wrong = seen.clone();
        wrong.inactive[0].endpoint = "different".into();
        for stale in [before, reordered, wrong] {
            let mut attempted = false;
            let result = runtime.block_on(save(&paths, proposal(), Some(stale), async |_, _, _| {
                attempted = true;
                Err(EngineError::invalid("unexpected probe"))
            }));
            assert!(result.is_err() && !attempted);
        }
        let mut duplicate = proposal();
        duplicate.key = pool.backups[0].value.expose().to_owned();
        assert!(runtime.block_on(save(&paths, duplicate, Some(seen.clone()), accept)).is_err());
        assert!(!paths.voice_providers_file().try_exists()?);
        let set = proposal();
        let (reply, target) = runtime.block_on(save(&paths, set.clone(), Some(seen.clone()), accept))?;
        assert!(target.is_none() && reply.inactive_pools.is_empty());
        assert!(reply.pools[0].keys.iter().map(|row| &row.key_id).eq(pool.order.iter()));
        assert_eq!(reply.pools[0].keys[2].name, "Office");
        assert!(!format!("{reply:?}").contains(&set.key));
        assert!(runtime.block_on(save(&paths, proposal(), Some(seen), accept)).is_err());
        let actual = ordered_keys(&paths, OPENROUTER_ID, "", &set.key)?;
        assert!(actual[0] == pool.backups[1].value && actual[1] == pool.backups[0].value && actual[2].expose() == set.key);
        Ok(())
    }

    #[test]
    fn e3796_same_mask_replacement_during_validation_survives_modern_and_legacy_saves() -> Result<(), Box<dyn Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for checked in [true, false] {
            let folder = tempfile::tempdir()?;
            let paths = Paths::new(folder.path());
            let prefix = new_id();
            let suffix = new_id();
            original(&paths, &format!("{prefix}a{suffix}"))?;
            let seen = snapshot(&paths)?;
            let during = paths.clone();
            let newer = format!("{prefix}b{suffix}");
            let value = newer.clone();
            let result = runtime.block_on(save(
                &paths,
                proposal(),
                checked.then_some(seen.clone()),
                async |_, _, candidate| {
                    blocking("concurrent edit", move || {
                        let _guard = lock();
                        original(&during, &value)
                    })
                    .await?;
                    accept("", "", candidate).await
                },
            ));
            assert!(result.is_err());
            assert!(seen == snapshot(&paths)?);
            assert!(ordered_keys(&paths, OPENROUTER_ID, "", &newer).is_ok());
        }
        Ok(())
    }

    #[test]
    fn e3796_changes_to_backup_priority_abort_an_inflight_replacement() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let current = new_id();
        original(&paths, &current)?;
        let mut vault = backups();
        write(&paths, &vault)?;
        let seen = snapshot(&paths)?;
        let during = paths.clone();
        vault.pools[0].order.reverse();
        let result = runtime.block_on(save(&paths, proposal(), Some(seen), async |_, _, candidate| {
            blocking("reorder alternatives", move || {
                let _guard = lock();
                write(&during, &vault)
            })
            .await?;
            accept("", "", candidate).await
        }));
        assert!(result.is_err());
        assert!(ordered_keys(&paths, OPENROUTER_ID, "", &current)?[0].expose() == current);
        Ok(())
    }

    #[test]
    fn e3796_validate_once_preserve_other_service_and_hide_provider_errors() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let candidate = proposal();
        let during = paths.clone();
        let other = new_id();
        let azure = other.clone();
        let seen = snapshot(&paths)?;
        let mut count = 0;
        const ENDPOINT: &str = "https://first.example.com";
        let (reply, _) = runtime.block_on(save(&paths, candidate.clone(), Some(seen), async |provider, target, key| {
            assert_eq!(provider, OPENROUTER_ID);
            assert!(target.is_empty() && key == candidate.key);
            count += 1;
            blocking("other provider", move || {
                let _guard = lock();
                let settings = serde_json::json!({"azure": {"endpoint": ENDPOINT, "key": azure, "region": "test", "set_ms": 1}});
                voice::write_state_file(&during, &during.voice_providers_file(), settings.to_string().as_bytes())
            })
            .await?;
            accept(provider, target, key).await
        }))?;
        assert_eq!(count, 1);
        assert!(ordered_keys(&paths, AZURE, ENDPOINT, &other).is_ok());
        assert_eq!(reply.pools.len(), 2);

        let next = proposal();
        let before = std::fs::read(paths.voice_providers_file())?;
        let failure = runtime
            .block_on(save(&paths, next.clone(), Some(snapshot(&paths)?), async |_, _, key| {
                Err(EngineError::invalid(format!("OpenRouter could not be reached ({key})")))
            }))
            .err()
            .ok_or("provider failure must abort")?;
        assert_eq!(failure.message, "Could not reach the provider.");
        assert!(before == std::fs::read(paths.voice_providers_file())?);
        Ok(())
    }

    #[test]
    fn e3796_azure_switch_uses_only_the_target_resource_and_returns_a_refresh_target() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let old = "https://first.example.com";
        let target = "https://next.example.com";
        let settings = serde_json::json!({"azure": {"endpoint": old, "key": new_id(), "region": "test", "set_ms": 1}});
        voice::write_state_file(&paths, &paths.voice_providers_file(), settings.to_string().as_bytes())?;
        let mut vault = backups();
        vault.pools[0].provider_id = AZURE.into();
        vault.pools[0].endpoint = old.into();
        let mut second = backups().pools.remove(0);
        second.provider_id = AZURE.into();
        second.endpoint = target.into();
        vault.pools.push(second);
        write(&paths, &vault)?;
        let reply = listed(&paths)?;
        let seen = pb::ConfigureVoiceProvider {
            active: reply.pools.first().cloned(),
            inactive: reply.inactive_pools,
            settings: None,
        };
        let request = pb::SetVoiceProvider {
            provider_id: AZURE.into(),
            endpoint: "next.example.com/".into(),
            key: new_id(),
        };
        let (saved, discover) = runtime.block_on(save(&paths, request.clone(), Some(seen), async |id, endpoint, value| {
            assert_eq!(id, AZURE);
            assert_eq!(endpoint, target);
            assert!(value == request.key);
            let accepted = serde_json::json!({"endpoint": endpoint, "key": value, "region": "test", "set_ms": 2});
            serde_json::from_value(accepted)
                .map(CheckedProvider::Azure)
                .map_err(|_| EngineError::invalid("Invalid fixture"))
        }))?;
        assert_eq!(discover.as_deref(), Some(target));
        assert_eq!(saved.pools[0].endpoint, target);
        assert_eq!(saved.inactive_pools[0].endpoint, old);
        let keys = ordered_keys(&paths, AZURE, target, &request.key)?;
        assert!(keys[0] == vault.pools[1].backups[1].value && keys[2].expose() == request.key);
        Ok(())
    }

    #[test]
    fn e3796_damaged_or_ambiguous_lists_are_never_resolved_by_a_provider_check() -> Result<(), Box<dyn Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let mut vault = backups();
        vault.pools.push(vault.pools[0].clone());
        write(&paths, &vault)?;
        for damaged in [false, true] {
            if damaged {
                voice::write_state_file(&paths, &paths.vault_file(), b"{")?;
            }
            let before = std::fs::read(paths.vault_file())?;
            let mut attempted = false;
            let result = runtime.block_on(save(&paths, proposal(), None, async |_, _, _| {
                attempted = true;
                Err(EngineError::invalid("unexpected probe"))
            }));
            assert!(!attempted && result.is_err());
            assert!(before == std::fs::read(paths.vault_file())?);
            assert!(!paths.voice_providers_file().try_exists()?);
        }
        Ok(())
    }
}
