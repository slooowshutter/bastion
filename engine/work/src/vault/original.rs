use super::*;
use crate::voice_providers::{self, AZURE, OPENROUTER_ID};
use pb::change_vault_pool::Action;

impl Engine {
    pub(crate) async fn remove_vault_original(&self, change: pb::ChangeVaultPool) -> Result<pb::Vault, EngineError> {
        let paths = self.paths().clone();
        blocking("remove original provider key", move || remove(&paths, change)).await
    }
}

fn remove(paths: &Paths, change: pb::ChangeVaultPool) -> Result<pb::Vault, EngineError> {
    let Some(Action::RemoveOriginal(expected)) = change.action else {
        return Err(EngineError::invalid("Confirm removal from the Vault."));
    };
    let guard = lock();
    let mut vault =
        parsed(paths)?.ok_or_else(|| EngineError::new(ErrorCode::FailedPrecondition, "Could not read the Vault. No keys were changed."))?;
    pools::edit_pool(&vault, &change.provider_id, &change.endpoint)?;
    // Compare and remove under one lock, including the endpoint and any alternatives that will become inactive.
    if expected.provider_id != change.provider_id
        || expected.endpoint != change.endpoint
        || expected.keys.iter().filter(|key| key.builtin && key.key_id == "primary").count() != 1
        || !answer(paths, &mut vault)?.pools.contains(&expected)
    {
        return Err(EngineError::not_found("This provider changed. Refresh the Vault and try again."));
    }
    match change.provider_id.as_str() {
        ELEVENLABS => voice::set_key_from_vault(paths, None)?,
        id @ (AZURE | OPENROUTER_ID) => voice_providers::remove_provider_locked(&guard, paths, id)?,
        _ => return Err(EngineError::invalid("Choose a voice provider.")),
    }
    answer(paths, &mut vault)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn request(pool: &pb::VaultPool) -> pb::ChangeVaultPool {
        pb::ChangeVaultPool {
            provider_id: pool.provider_id.clone(),
            endpoint: pool.endpoint.clone(),
            action: Some(Action::RemoveOriginal(pool.clone())),
        }
    }

    #[test]
    fn e4660_matching_visible_rows_cannot_hide_an_ambiguous_original_removal() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let config = serde_json::to_vec(&json!({"api_key": new_id(), "agent_id": new_id()}))?;
        voice::write_state_file(&paths, &paths.voice_file(), &config)?;
        let id = new_id();
        for duplicate in [false, true] {
            let order = if duplicate { vec!["primary", id.as_str()] } else { vec!["primary"] };
            let pool = serde_json::from_value(json!({
                "provider_id": ELEVENLABS, "endpoint": "", "primary_name": "Original",
                "order": order, "backups": [stored(&id, "Second", &new_id())]
            }))?;
            let mut vault = VaultFile {
                keys: vec![],
                pools: vec![pool],
            };
            if duplicate {
                vault.pools.push(vault.pools[0].clone());
            }
            write(&paths, &vault)?;
            let before = std::fs::read(paths.vault_file())?;
            let visible = listed(&paths)?.pools.remove(0);
            assert!(remove(&paths, request(&visible)).is_err());
            assert!(std::fs::read(paths.vault_file())? == before && std::fs::read(paths.voice_file())? == config);
        }
        Ok(())
    }

    #[test]
    fn e3224_removal_cannot_retarget_a_replaced_provider_or_its_new_resource() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = Paths::new(dir.path());
        let provider_file = paths.voice_providers_file();
        let other = new_id();
        let configure = |endpoint: &str| {
            let config = json!({
                "azure": {"endpoint": endpoint, "key": new_id(), "region": "test", "set_ms": 1},
                "openrouter": {"key": other, "set_ms": 1}
            });
            voice::write_state_file(&paths, &provider_file, config.to_string().as_bytes())
        };
        let resource = "https://first.example.com";
        configure(resource)?;
        let azure = || -> Result<_, Box<dyn std::error::Error>> {
            Ok(listed(&paths)?
                .pools
                .into_iter()
                .find(|p| p.provider_id == AZURE)
                .ok_or("missing Azure")?)
        };
        let stale = request(&azure()?);
        configure(resource)?;
        assert!(remove(&paths, stale).is_err());
        let current = request(&azure()?);
        voice::write_state_file(&paths, &paths.vault_file(), b"[")?;
        assert!(remove(&paths, current).is_err());
        assert_eq!(std::fs::read(paths.vault_file())?, b"[");
        write(&paths, &VaultFile::default())?;
        let stale = request(&azure()?);
        configure("https://second.example.com")?;
        assert!(remove(&paths, stale).is_err());
        let current = azure()?;
        let mut wrong = request(&current);
        wrong.provider_id = OPENROUTER_ID.into();
        assert!(remove(&paths, wrong).is_err());
        let mut partial = current.clone();
        partial.keys.clear();
        assert!(remove(&paths, request(&partial)).is_err());
        let after = remove(&paths, request(&current))?;
        assert!(remove(&paths, request(&current)).is_err());
        assert!(!voice_providers::legacy_speech_enabled(&paths));
        assert_eq!(after.pools.len(), 1);
        assert_eq!(after.pools[0].provider_id, OPENROUTER_ID);
        assert!(after.pools[0].keys[0].masked == masked_text(&other));
        assert!(remove(&paths, request(&after.pools[0]))?.pools.is_empty());
        Ok(())
    }

    #[test]
    fn e3224_changing_the_list_cancels_removal_and_confirmation_preserves_the_backup() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = Paths::new(dir.path());
        let config = json!({"api_key": new_id(), "agent_id": new_id()});
        voice::write_state_file(&paths, &paths.voice_file(), config.to_string().as_bytes())?;
        let stale = listed(&paths)?.pools.remove(0);
        let id = new_id();
        let pool = serde_json::from_value(json!({
            "provider_id": ELEVENLABS, "endpoint": "", "primary_name": "Original",
            "order": [&id, "primary"], "backups": [stored(&id, "Second", &new_id())]
        }))?;
        write(
            &paths,
            &VaultFile {
                keys: vec![],
                pools: vec![pool],
            },
        )?;
        assert!(remove(&paths, request(&stale)).is_err());
        let current = listed(&paths)?.pools.remove(0);
        let mut reordered = current.clone();
        reordered.keys.reverse();
        assert!(remove(&paths, request(&reordered)).is_err());
        let after = remove(&paths, request(&current))?;
        assert!(!paths.voice_file().try_exists()?);
        assert!(after.pools.is_empty());
        assert_eq!(after.inactive_pools.len(), 1);
        assert_eq!(after.inactive_pools[0].keys, current.keys[..1]);
        Ok(())
    }
}
