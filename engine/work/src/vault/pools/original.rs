//! A checked replacement keeps its original's name and position.
use super::*;
use bastion_protocol::ids::is_valid_id;

pub(super) fn replace(paths: &Paths, provider: &str, endpoint: &str, request: pb::ReplaceVaultOriginal) -> Result<pb::Vault, EngineError> {
    let expected = request.expected.ok_or_else(selection_changed)?;
    let set = request.replacement.ok_or_else(selection_changed)?;
    if (provider != ELEVENLABS && !is_valid_id(provider)) || !endpoint.is_empty() || set.key_id != provider || !set.name.is_empty() {
        return Err(selection_changed());
    }
    let value = checked_value(&set)?;
    let _guard = lock();
    // A parse error must leave the damaged file in place, including its alternatives.
    let mut vault = parsed(paths)?.ok_or_else(selection_changed)?;
    let current = Primaries::read(paths, &mut vault);
    let primary = current.original(provider, "").ok_or_else(selection_changed)?;
    let mut pools = vault.pools.iter().filter(|pool| pool.provider_id == provider);
    let default = Pool::new(provider.into(), String::new());
    let pool = pools.next().unwrap_or(&default);
    if pools.next().is_some() || !pool.endpoint.is_empty() || !pool.matches_listing(primary, &expected) {
        return Err(selection_changed());
    }
    let mut labels = HashSet::new();
    let mut values = HashSet::new();
    for (id, name, key) in pool.entries(Some(primary)) {
        let saved = key.value.expose();
        if (id != PRIMARY && !is_valid_id(id))
            || name.trim().is_empty()
            || name.len() > VAULT_NAME_MAX_BYTES
            || name.chars().any(char::is_control)
            || !labels.insert(name.to_lowercase())
            || saved.trim().is_empty()
            || saved.chars().any(char::is_control)
            || (provider == ELEVENLABS && !voice::is_token(saved))
            || !values.insert(saved)
        {
            return Err(selection_changed());
        }
    }

    let mut owners = vault.keys.iter().enumerate().filter(|(_, key)| key.key_id == provider);
    if provider == ELEVENLABS {
        if owners.next().is_some() {
            return Err(selection_changed());
        }
        check_primary(&vault, provider, "", value)?;
        voice::set_key_from_vault(paths, Some(value))?;
    } else {
        let (index, _) = owners.next().ok_or_else(selection_changed)?;
        if owners.next().is_some() || checked_name(&vault, &primary.name, provider)? != primary.name {
            return Err(selection_changed());
        }
        check_owner_primary(&vault, provider, &primary.name, value)?;
        replace_key(&mut vault.keys[index], &primary.name, value)?;
        write(paths, &vault)?;
    }
    answer(paths, &mut vault)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    type TestResult = Result<(), Box<dyn std::error::Error>>;

    fn request(pool: &pb::VaultPool, value: &str) -> pb::ReplaceVaultOriginal {
        pb::ReplaceVaultOriginal {
            expected: Some(pool.clone()),
            replacement: Some(pb::SetVaultKey {
                key_id: pool.provider_id.clone(),
                value: value.to_owned(),
                ..Default::default()
            }),
        }
    }

    fn alternatives(id: &str, value: &str) -> Pool {
        let mut pool = Pool::new(id.into(), String::new());
        pool.primary_name = "Original account".into();
        let backup = stored(&new_id(), "Preferred", value);
        pool.order.insert(0, backup.key_id.clone());
        pool.backups.push(backup);
        pool
    }

    #[test]
    fn e4203_originals_cannot_reuse_an_alias_and_deletion_cannot_unmask_an_old_label() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let old = new_id();
        let config = serde_json::json!({"api_key": old, "agent_id": new_id()});
        voice::write_state_file(&paths, &paths.voice_file(), &serde_json::to_vec(&config)?)?;
        let id = new_id();
        let mut group = alternatives(ELEVENLABS, &new_id());
        group.primary_name = old.clone();
        write(
            &paths,
            &VaultFile {
                keys: vec![stored(&id, "Other", &new_id())],
                pools: vec![group, alternatives(&id, &new_id())],
            },
        )?;
        let shown = listed(&paths)?;
        for pool in &shown.pools {
            assert!(replace(&paths, &pool.provider_id, "", request(pool, "Preferred")).is_err());
        }
        let (after, _) = remove_key(&paths, ELEVENLABS)?;
        assert_eq!(after, listed(&paths)?);
        assert!(!read(&paths)?.labels().any(|label| label == old));
        Ok(())
    }

    #[test]
    fn e3852_same_mask_voice_replacement_advances_file_revision_and_keeps_agent() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let value = || format!("same{}mask", new_id());
        let original = value();
        let agent = new_id();
        let file = paths.voice_file();
        let config = serde_json::json!({"api_key":original, "agent_id":agent});
        voice::write_state_file(&paths, &file, &serde_json::to_vec(&config)?)?;
        // Simulate the clock moving backward between two saves.
        std::fs::File::open(&file)?.set_modified(std::time::SystemTime::now() + bastion_core::limits::COMMAND_RESULT_TTL)?;
        let backup = new_id();
        write(
            &paths,
            &VaultFile {
                pools: vec![alternatives(ELEVENLABS, &backup)],
                ..Default::default()
            },
        )?;
        let alternatives_before = std::fs::read(paths.vault_file())?;
        let initial = listed(&paths)?;
        let shown = &initial.pools[0];
        let previous = std::fs::read(&file)?;
        for bad in [&backup, "invalid header", ""] {
            assert!(replace(&paths, ELEVENLABS, "", request(shown, bad)).is_err());
            assert!(std::fs::read(&file)? == previous);
        }

        let next = value();
        let saved = replace(&paths, ELEVENLABS, "", request(shown, &next))?;
        let mut expected = shown.clone();
        expected.keys[1].set_ms += 1;
        assert_eq!(saved.pools, [expected]);
        assert!(!format!("{saved:?}").contains(&next));
        let after = std::fs::read(&file)?;
        let kept: serde_json::Value = serde_json::from_slice(&after)?;
        assert!(kept["agent_id"] == agent && kept["api_key"] == next);
        assert_eq!(std::fs::metadata(&file)?.permissions().mode() & 0o777, 0o600);
        assert!(replace(&paths, ELEVENLABS, "", request(shown, &value())).is_err());
        assert!(std::fs::read(&file)? == after);
        assert!(std::fs::read(paths.vault_file())? == alternatives_before);

        let last = request(&saved.pools[0], &value());
        set_key(&paths, last.replacement.as_ref().ok_or("missing value")?)?;
        assert!(replace(&paths, ELEVENLABS, "", last).is_err());
        voice::set_key_from_vault(&paths, None)?;
        assert!(replace(&paths, ELEVENLABS, "", request(shown, &value())).is_err());
        assert!(!file.try_exists()?);
        assert!(std::fs::read(paths.vault_file())? == alternatives_before);
        Ok(())
    }

    #[test]
    fn e3852_owner_checks_the_entire_order_and_keeps_legacy_speech_scope() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let value = || format!("area1:{}", new_id());
        let primary = stored(&id, voice_providers::LEGACY_AZURE_KEY, &value());
        let backup = value();
        let pool = alternatives(&id, &backup);
        write(
            &paths,
            &VaultFile {
                keys: vec![primary],
                pools: vec![pool.clone()],
            },
        )?;
        let listing = listed(&paths)?;
        let shown = &listing.pools[0];
        let previous = std::fs::read(paths.vault_file())?;
        for bad in [backup, format!("area2:{}", new_id()), new_id()] {
            let Err(error) = replace(&paths, &id, "", request(shown, &bad)) else {
                return Err("wrong region or duplicate".into());
            };
            assert!(!error.message.contains(&bad));
        }
        let next = value();
        let mut reordered = shown.clone();
        reordered.keys.reverse();
        let mut renamed = shown.clone();
        renamed.keys[0].name = "Another".into();
        let mut partial = shown.clone();
        partial.keys.remove(0);
        for stale in [reordered, renamed, partial] {
            assert!(replace(&paths, &id, "", request(&stale, &next)).is_err());
        }
        assert!(std::fs::read(paths.vault_file())? == previous);
        let saved = replace(&paths, &id, "", request(shown, &next))?;
        let owner = read(&paths)?;
        assert!(owner.keys[0].value.expose() == next && owner.pools.as_slice() == std::slice::from_ref(&pool));
        assert_eq!(saved.pools[0].keys[0], shown.keys[0]);
        assert!(saved.pools[0].keys[1].set_ms > shown.keys[1].set_ms);
        assert!(replace(&paths, &id, "", request(shown, &value())).is_err());
        replace(&paths, &id, "", request(&saved.pools[0], &value()))?;
        Ok(())
    }

    #[test]
    fn e3852_refuses_invalid_targets_and_damaged_or_ambiguous_lists_before_writing() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let primary = stored(&id, "Other service", &new_id());
        let pool = alternatives(&id, &new_id());
        let shown = pool.listed(&primary.name, Some(&primary));
        let update = request(&shown, &new_id());
        let file = paths.vault_file();
        let fixture = || VaultFile {
            keys: vec![primary.clone()],
            pools: vec![pool.clone()],
        };
        write(&paths, &fixture())?;
        let before = std::fs::read(&file)?;
        for provider in [X, AZURE, OPENROUTER_ID, ELEVENLABS, ""] {
            assert!(replace(&paths, provider, "", update.clone()).is_err());
        }
        assert!(replace(&paths, &id, "wrong", update.clone()).is_err());
        for case in 0..5 {
            let mut bad = update.clone();
            let set = bad.replacement.as_mut().ok_or("missing replacement")?;
            match case {
                0 => bad.expected = None,
                1 => bad.replacement = None,
                2 => set.key_id = new_id(),
                3 => set.name = "Renamed".into(),
                _ => set.value = "x".repeat(VAULT_VALUE_MAX_BYTES + 1),
            }
            assert!(replace(&paths, &id, "", bad).is_err());
        }
        assert!(std::fs::read(&file)? == before);
        for case in 0..4 {
            let mut vault = fixture();
            match case {
                0 => vault.keys.push(primary.clone()),
                1 => vault.pools.push(pool.clone()),
                2 => vault.pools[0].order.push(PRIMARY.into()),
                _ => vault.pools[0].backups.push(stored(&new_id(), "Hidden", &new_id())),
            }
            write(&paths, &vault)?;
            let before = std::fs::read(&file)?;
            assert!(replace(&paths, &id, "", update.clone()).is_err());
            assert!(std::fs::read(&file)? == before);
        }
        voice::write_state_file(&paths, &file, b"{")?;
        assert!(replace(&paths, &id, "", update).is_err());
        assert_eq!(std::fs::read(&file)?, b"{");
        Ok(())
    }
}
