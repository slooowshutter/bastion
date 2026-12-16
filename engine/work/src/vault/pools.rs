use super::*;
use crate::voice_providers::{self, AZURE, OPENROUTER_ID};
use pb::change_vault_pool::Action;
use pb::checked_vault_edit::Action as Edit;
use pb::reviewed_vault_edit::Action as Reviewed;
use std::collections::HashSet;

mod original;
pub(crate) mod provider;

const PRIMARY: &str = "primary";
const PRIMARY_NAME: &str = "Primary";

/// The original stays in the file its provider owns. Only its alias and place are stored here.
#[derive(Clone, Serialize, Deserialize, PartialEq)]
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

fn provider_name(provider: &str, endpoint: &str) -> Option<&'static str> {
    match provider {
        AZURE if voice_providers::stored_endpoint(endpoint) => Some("Microsoft Azure"),
        OPENROUTER_ID if endpoint.is_empty() => Some("OpenRouter"),
        ELEVENLABS if endpoint.is_empty() => Some(ELEVENLABS_NAME),
        _ => None,
    }
}

/// Read under the Vault lock. An unavailable original is neither usable nor
/// known to be absent, so its backups cannot be offered for deletion.
#[derive(Default)]
pub(super) struct Primaries {
    rows: Vec<Primary>,
    unavailable: HashSet<&'static str>,
}

impl Primaries {
    pub(super) fn read(paths: &Paths, vault: &mut VaultFile) -> Self {
        let mut current = Self::default();
        match voice::vault_view(paths) {
            Ok(Some((value, set_ms))) => current.rows.push(Primary {
                key: StoredKey {
                    key_id: ELEVENLABS.into(),
                    name: ELEVENLABS_NAME.into(),
                    value,
                    set_ms,
                },
                endpoint: String::new(),
            }),
            Ok(None) if matches!(paths.voice_file().try_exists(), Ok(false)) => {}
            _ => {
                tracing::warn!("the ElevenLabs key file is unreadable or malformed");
                current.unavailable.insert(ELEVENLABS);
            }
        }
        if let Some(providers) = voice_providers::checked_vault_primaries(paths) {
            for (provider, endpoint, value, set_ms) in providers {
                let Some(name) = provider_name(provider, &endpoint).filter(|_| voice::is_token(value.expose())) else {
                    tracing::warn!(provider, "invalid provider endpoint or key");
                    current.unavailable.insert(provider);
                    continue;
                };
                current.rows.push(Primary {
                    key: StoredKey {
                        key_id: provider.into(),
                        name: name.into(),
                        value,
                        set_ms,
                    },
                    endpoint,
                });
            }
        } else {
            current.unavailable.extend([AZURE, OPENROUTER_ID]);
        }
        vault.protect_labels(&current);
        for owner in vault.keys.iter().filter(|key| is_owners(key)) {
            current.rows.push(Primary {
                key: StoredKey {
                    key_id: owner.key_id.clone(),
                    name: owner.name.clone(),
                    value: Secret::new(owner.value.expose().to_owned()),
                    set_ms: owner.set_ms,
                },
                endpoint: String::new(),
            });
        }
        current
    }

    pub(super) fn original(&self, provider: &str, endpoint: &str) -> Option<&StoredKey> {
        self.rows
            .iter()
            .find(|p| p.key.key_id == provider && p.endpoint == endpoint)
            .map(|p| &p.key)
    }

    fn inactive(&self, provider: &str, endpoint: &str) -> Option<&'static str> {
        if self.unavailable.contains(provider) || self.original(provider, endpoint).is_some() {
            return None;
        }
        provider_name(provider, endpoint)
    }
}

pub(crate) fn matches_value(label: &str, value: &str) -> bool {
    let label = label.trim();
    if value.is_empty() || label.is_empty() {
        return false;
    }
    // A short value may be an ordinary part of a public name.
    if label.is_ascii() && value.is_ascii() {
        return if value.len() < VAULT_MASK_MIN_CHARS {
            label.eq_ignore_ascii_case(value)
        } else {
            label
                .as_bytes()
                .windows(value.len())
                .any(|part| part.eq_ignore_ascii_case(value.as_bytes()))
        };
    }
    if value.chars().count() < VAULT_MASK_MIN_CHARS {
        label.to_lowercase() == value.to_lowercase()
    } else {
        label.to_lowercase().contains(&value.to_lowercase())
    }
}

fn invalid_entry() -> EngineError {
    EngineError::invalid("Check the key name and value.")
}

impl VaultFile {
    fn labels(&self) -> impl Iterator<Item = &str> {
        self.keys.iter().filter(|key| is_owners(key)).map(|key| key.name.as_str()).chain(
            self.pools
                .iter()
                .flat_map(|pool| std::iter::once(pool.primary_name.as_str()).chain(pool.backups.iter().map(|key| key.name.as_str()))),
        )
    }

    fn is_secret(&self, current: &Primaries, label: &str) -> bool {
        // Only legacy Speech sends part of a stored value as a credential.
        let matches_speech = |entry: &StoredKey| speech_parts(entry.value.expose()).is_some_and(|(_, key)| matches_value(label, key));
        self.keys
            .iter()
            .chain(self.pools.iter().flat_map(|pool| &pool.backups))
            .chain(current.rows.iter().map(|row| &row.key))
            .any(|key| matches_value(label, key.value.expose()))
            || self.keys.iter().filter(|owner| speech_owner(owner)).any(|owner| {
                matches_speech(owner)
                    || self
                        .pools
                        .iter()
                        .filter(|pool| pool.provider_id == owner.key_id)
                        .flat_map(|pool| &pool.backups)
                        .any(matches_speech)
            })
    }

    fn check_public_names(&self, value: &str) -> Result<(), EngineError> {
        if matches_value(PRIMARY_NAME, value) || self.labels().any(|label| matches_value(label, value)) {
            return Err(invalid_entry());
        }
        Ok(())
    }

    // Compare both submitted fields with the old list too. A combined rename and
    // replacement must not turn a retired credential into the new public name.
    pub(super) fn check_input(&self, current: &Primaries, name: &str, value: &str) -> Result<(), EngineError> {
        self.check_fields(current, name, value, name.eq_ignore_ascii_case(voice_providers::LEGACY_AZURE_KEY))
    }

    fn check_fields(&self, current: &Primaries, name: &str, value: &str, speech: bool) -> Result<(), EngineError> {
        if matches_value(name, value) || (!name.is_empty() && self.is_secret(current, name)) {
            return Err(invalid_entry());
        }
        if speech && let Some((_, key)) = speech_parts(value) {
            if matches_value(name, key) {
                return Err(invalid_entry());
            }
            self.check_public_names(key)?;
        }
        self.check_public_names(value)
    }

    // Older clients could save a secret in a public label. Derive the same
    // safe names on reads and checked edits, including inactive alternatives.
    fn protect_labels(&mut self, current: &Primaries) {
        let mut replacements = std::collections::HashMap::new();
        let mut next = 0;
        for label in self.labels().filter(|name| self.is_secret(current, name)) {
            loop {
                next += 1;
                let alias = format!("Private key {next}");
                if !self.is_secret(current, &alias) && self.check_public_names(&alias).is_ok() {
                    replacements.insert(label.to_owned(), alias);
                    break;
                }
            }
        }
        if replacements.is_empty() {
            return;
        }
        let protect = |label: &mut String| {
            if let Some(alias) = replacements.get(label) {
                label.clone_from(alias);
            }
        };
        for key in self.keys.iter_mut().filter(|key| is_owners(key)) {
            protect(&mut key.name);
        }
        for pool in &mut self.pools {
            protect(&mut pool.primary_name);
            for key in &mut pool.backups {
                protect(&mut key.name);
            }
        }
    }
}

// An original stored outside vault.json can disappear without a Vault write.
// Retire any unsafe labels first, while the old value is still available.
pub(crate) fn retire_labels(paths: &Paths, provider: &str, old: &str) -> Result<(), EngineError> {
    let mut vault = match parsed(paths) {
        Ok(Some(file)) => file,
        // CONTRACTS-18 §2.2: even an unreadable Vault must allow voice to turn off.
        Ok(None) if provider == ELEVENLABS => return Ok(()),
        Err(cause) if provider == ELEVENLABS => {
            tracing::warn!(%cause, "Could not read Vault labels during ElevenLabs change");
            return Ok(());
        }
        Ok(None) => return Err(EngineError::invalid("The Vault file is damaged.")),
        Err(cause) => return Err(cause),
    };
    if vault.labels().any(|name| matches_value(name, old)) {
        Primaries::read(paths, &mut vault);
        if vault.labels().any(|name| matches_value(name, old)) {
            return Err(selection_changed());
        }
        write(paths, &vault)?;
    }
    Ok(())
}

pub(super) fn stored_count(vault: &VaultFile) -> usize {
    vault.keys.iter().filter(|key| is_owners(key)).count() + vault.pools.iter().map(|pool| pool.backups.len()).sum::<usize>()
}

fn selected<'a>(vault: &'a VaultFile, provider: &str, endpoint: &str) -> Option<&'a Pool> {
    vault.pools.iter().find(|p| p.provider_id == provider && p.endpoint == endpoint)
}

// A built-in original lives outside vault.json. A custom pool belongs to exactly one row in it.
fn valid_scope(vault: &VaultFile, provider: &str, endpoint: &str) -> bool {
    let owners = vault.keys.iter().filter(|key| key.key_id == provider).count();
    match provider_name(provider, endpoint) {
        Some(_) => owners == 0,
        None => owners == 1 && bastion_protocol::ids::is_valid_id(provider),
    }
}

// The masked list can hide missing priority entries or a second pool. Check ownership
// and every ID, but allow a damaged credential to be removed from an identifiable list.
pub(super) fn edit_pool<'a>(vault: &'a VaultFile, provider: &str, endpoint: &str) -> Result<Option<&'a Pool>, EngineError> {
    let mut matching = vault.pools.iter().filter(|p| p.provider_id == provider && p.endpoint == endpoint);
    let pool = matching.next();
    if !valid_scope(vault, provider, endpoint) || matching.next().is_some() || pool.is_some_and(|p| !p.complete_order()) {
        return Err(selection_changed());
    }
    Ok(pool)
}

/// A CLI may supply the initial ElevenLabs agent only before any credentials exist.
pub(crate) fn has_voice_backups(_guard: &MutexGuard<'_, ()>, paths: &Paths) -> Result<bool, EngineError> {
    Ok(has_backups(&read(paths)?, ELEVENLABS))
}

pub(super) fn has_backups(vault: &VaultFile, provider: &str) -> bool {
    vault
        .pools
        .iter()
        .any(|pool| pool.provider_id == provider && !pool.backups.is_empty())
}

pub(super) fn check_primary(vault: &VaultFile, provider: &str, endpoint: &str, value: &str) -> Result<(), EngineError> {
    vault.check_public_names(value)?;
    if selected(vault, provider, endpoint).is_some_and(|p| p.backups.iter().any(|key| key.value.expose() == value)) {
        return Err(EngineError::new(ErrorCode::AlreadyExists, "This key is already in the list."));
    }
    Ok(())
}

fn speech_owner(owner: &StoredKey) -> bool {
    is_owners(owner) && owner.name.eq_ignore_ascii_case(voice_providers::LEGACY_AZURE_KEY)
}

fn speech_parts(value: &str) -> Option<(&str, &str)> {
    let (region, key) = value.split_once(':')?;
    (!region.is_empty() && region.chars().all(|c| c.is_ascii_alphanumeric()) && voice::is_token(key)).then_some((region, key))
}

pub(super) fn check_owner_primary(vault: &VaultFile, id: &str, name: &str, value: &str) -> Result<(), EngineError> {
    check_primary(vault, id, "", value)?;
    if name.eq_ignore_ascii_case(voice_providers::LEGACY_AZURE_KEY) {
        // Check the remaining alternatives, not the old original. This also permits repairing a mismatched original.
        let original = speech_parts(value);
        if let Some((_, key)) = original {
            vault.check_public_names(key)?;
        }
        let region = original.map(|(region, _)| region);
        let backups = vault
            .pools
            .iter()
            .filter(|pool| pool.provider_id == id)
            .flat_map(|pool| &pool.backups);
        for backup in backups {
            let Some((_, key)) = speech_parts(backup.value.expose()).filter(|(target, _)| Some(*target) == region) else {
                return Err(EngineError::invalid(
                    "Use region:key for the same Azure Speech region as every alternative, or remove incompatible alternatives first.",
                ));
            };
            // Renaming another owner group to Azure Speech also activates its alternatives.
            vault.check_public_names(key)?;
        }
    }
    Ok(())
}

/// Keep the order and original consistent across a write to a separate provider file.
pub(crate) fn guard_primary(paths: &Paths, provider: &str, endpoint: &str, value: &str) -> Result<MutexGuard<'static, ()>, EngineError> {
    let guard = lock();
    check_locked_primary(&guard, paths, provider, endpoint, value)?;
    Ok(guard)
}

/// A CLI voice request must check the existing file before looking at any backups.
pub(crate) fn check_locked_primary(
    _guard: &MutexGuard<'_, ()>,
    paths: &Paths,
    provider: &str,
    endpoint: &str,
    value: &str,
) -> Result<(), EngineError> {
    match read(paths) {
        Ok(vault) => check_primary(&vault, provider, endpoint, value)?,
        // CONTRACTS-18 2.2 allows voice.json updates even when the Vault is unreadable.
        Err(cause) if provider == ELEVENLABS => tracing::warn!(%cause, "could not check ElevenLabs alternatives"),
        Err(cause) => return Err(cause),
    }
    Ok(())
}

impl Pool {
    fn new(provider_id: String, endpoint: String) -> Self {
        Self {
            provider_id,
            endpoint,
            primary_name: PRIMARY_NAME.into(),
            order: vec![PRIMARY.into()],
            backups: Vec::new(),
        }
    }

    fn entries<'a>(&'a self, primary: Option<&'a StoredKey>) -> impl Iterator<Item = (&'a str, &'a str, &'a StoredKey)> {
        self.order.iter().filter_map(move |id| {
            if id == PRIMARY {
                primary.map(|key| (PRIMARY, self.primary_name.as_str(), key))
            } else {
                self.backups
                    .iter()
                    .find(|k| k.key_id == *id)
                    .map(|key| (id.as_str(), key.name.as_str(), key))
            }
        })
    }

    fn checked(&self, primary: Option<&StoredKey>, edit: pb::CheckedVaultEdit) -> Result<Action, EngineError> {
        let action = edit.action.ok_or_else(|| EngineError::invalid("Choose a key action."))?;
        let key_id = match &action {
            Edit::Save(save) => &save.key_id,
            Edit::RemoveId(id) | Edit::RemoveInactiveId(id) => id,
        };
        let matches = self
            .entries(primary)
            .any(|(id, name, key)| id == key_id && name == edit.previous_name && key.set_ms == edit.previous_set_ms);
        if key_id.is_empty() || !matches {
            return Err(EngineError::invalid("This key changed. Refresh the Vault and try again."));
        }
        Ok(match action {
            Edit::Save(save) => Action::Save(save),
            Edit::RemoveId(id) => Action::RemoveId(id),
            Edit::RemoveInactiveId(id) => Action::RemoveInactiveId(id),
        })
    }

    // Match the exact public listing after protecting private labels. The raw list
    // is checked separately across a provider probe, before any write.
    fn reviewed(&self, name: &str, primary: Option<&StoredKey>, edit: pb::ReviewedVaultEdit) -> Result<Action, EngineError> {
        let expected = edit.expected.ok_or_else(selection_changed)?;
        if self
            .backups
            .iter()
            .any(|key| !bastion_protocol::ids::is_valid_id(&key.key_id) || key.key_id == self.provider_id)
            || self.listed(name, primary) != expected
        {
            return Err(selection_changed());
        }
        match (primary, edit.action) {
            (Some(_), Some(Reviewed::Save(save))) => Ok(Action::Save(save)),
            (Some(_), Some(Reviewed::RemoveId(id))) => Ok(Action::RemoveId(id)),
            (None, Some(Reviewed::RemoveInactiveId(id))) => Ok(Action::RemoveInactiveId(id)),
            _ => Err(selection_changed()),
        }
    }

    fn remove_backup(&mut self, id: &str) -> Result<(), EngineError> {
        if id == PRIMARY {
            return Err(EngineError::invalid("Remove the original key from its provider."));
        }
        let index = self
            .backups
            .iter()
            .position(|k| k.key_id == id)
            .ok_or_else(|| EngineError::not_found(NOT_IN_VAULT))?;
        self.backups.remove(index);
        self.order.retain(|other| other != id);
        Ok(())
    }

    fn apply(&mut self, primary: &StoredKey, action: Action, full: bool) -> Result<(), EngineError> {
        match action {
            Action::Checked(edit) => {
                let action = self.checked(Some(primary), edit)?;
                return self.apply(primary, action, full);
            }
            Action::ReviewedEdit(edit) => {
                let action = self.reviewed(&primary.name, Some(primary), edit)?;
                return self.apply(primary, action, full);
            }
            Action::CheckedOrder(checked) => {
                let expected = checked.expected.ok_or_else(selection_changed)?;
                if !self.matches_listing(primary, &expected) {
                    return Err(selection_changed());
                }
                let order = checked.order.ok_or_else(selection_changed)?;
                return self.apply(primary, Action::Order(order), full);
            }
            Action::Order(new) => {
                let existing: HashSet<_> = self.order.iter().collect();
                if self.order != new.previous_ids || existing.len() != new.key_ids.len() || existing != new.key_ids.iter().collect() {
                    return Err(EngineError::invalid("The keys have changed. Refresh the Vault and try again."));
                }
                self.order = new.key_ids;
            }
            Action::RemoveCustom(_) | Action::RemoveOriginal(_) => return Err(EngineError::invalid("Confirm removal from the Vault.")),
            Action::ReplaceOriginal(_) => return Err(EngineError::invalid("Replace the original key from its provider.")),
            Action::ConfigureProvider(_) => return Err(EngineError::invalid("Use the voice provider controls.")),
            Action::ConfigureElevenlabs(_) => return Err(EngineError::invalid("Set up ElevenLabs from the local Vault.")),
            Action::Verify(_) => return Err(EngineError::invalid("Verify a saved key separately.")),
            Action::RemoveId(id) => self.remove_backup(&id)?,
            Action::RemoveInactiveId(_) => return Err(EngineError::invalid("This provider is active. Refresh the Vault.")),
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
                if speech_owner(primary)
                    && !value.is_empty()
                    && !speech_parts(value)
                        .is_some_and(|(region, _)| primary.value.expose().split_once(':').is_some_and(|(target, _)| target == region))
                {
                    return Err(EngineError::invalid("Use region:key with the original Azure Speech region."));
                }
                for (id, label, key) in self.entries(Some(primary)) {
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
                            replace_key(key, name, value)?;
                        }
                    }
                }
            }
        }
        Ok(())
    }
}

impl Pool {
    // A damaged order can hide a backup from the masked listing.
    fn complete_order(&self) -> bool {
        let order: HashSet<_> = self.order.iter().map(String::as_str).collect();
        let mut ids = HashSet::from([PRIMARY]);
        self.order.len() == self.backups.len() + 1
            && self
                .backups
                .iter()
                .all(|key| !key.key_id.is_empty() && ids.insert(key.key_id.as_str()))
            && ids == order
    }

    fn matches_listing(&self, primary: &StoredKey, expected: &pb::VaultPool) -> bool {
        self.complete_order() && self.listed(&primary.name, Some(primary)) == *expected
    }

    fn listed(&self, name: &str, primary: Option<&StoredKey>) -> pb::VaultPool {
        pb::VaultPool {
            checked_edits: true,
            provider_id: self.provider_id.clone(),
            name: name.into(),
            endpoint: self.endpoint.clone(),
            keys: self
                .entries(primary)
                .map(|(id, label, entry)| row(id, label, name, Some((&entry.value, entry.set_ms)), id == PRIMARY))
                .collect(),
        }
    }
}

impl Primaries {
    pub(super) fn listed(&self, vault: &VaultFile) -> (Vec<pb::VaultPool>, Vec<pb::VaultPool>) {
        let active = self
            .rows
            .iter()
            .map(|Primary { key, endpoint }| {
                let default = Pool::new(key.key_id.clone(), endpoint.clone());
                selected(vault, &key.key_id, endpoint)
                    .unwrap_or(&default)
                    .listed(&key.name, Some(key))
            })
            .collect();
        let inactive = vault
            .pools
            .iter()
            .filter_map(|pool| {
                let name = self.inactive(&pool.provider_id, &pool.endpoint)?;
                let listing = pool.listed(name, None);
                (!listing.keys.is_empty()).then_some(listing)
            })
            .collect();
        (active, inactive)
    }
}

fn selection_changed() -> EngineError {
    EngineError::not_found("This key changed. Refresh the Vault and try again.")
}

// Caller holds the Vault lock. Never move a broken file aside on a read-only check.
fn saved_key(paths: &Paths, expected: &pb::VaultPool, id: &str) -> Result<(Secret, VaultFile), EngineError> {
    let provider = expected.provider_id.as_str();
    let endpoint = expected.endpoint.as_str();
    provider_name(provider, endpoint).ok_or_else(|| EngineError::invalid("This provider cannot check keys."))?;
    let mut vault = parsed(paths)
        .map_err(|_| EngineError::invalid("Could not read the Vault."))?
        .ok_or_else(|| EngineError::invalid("The Vault file is damaged."))?;
    // Reject an unusable pool before protecting labels, then compare the protected listing.
    runtime_pool(&vault, provider, endpoint)?;
    let current = Primaries::read(paths, &mut vault);
    let primary = current.original(provider, endpoint).ok_or_else(selection_changed)?;
    let default = Pool::new(provider.into(), endpoint.into());
    let pool = selected(&vault, provider, endpoint).unwrap_or(&default);
    if pool.listed(&primary.name, Some(primary)) != *expected {
        return Err(selection_changed());
    }
    let (_, _, entry) = pool
        .entries(Some(primary))
        .find(|(key, _, _)| *key == id)
        .ok_or_else(selection_changed)?;
    let value = entry.value.expose();
    if value.len() > VAULT_VALUE_MAX_BYTES || !voice::is_token(value) {
        return Err(EngineError::invalid("The saved key is malformed."));
    }
    Ok((Secret::new(value.to_owned()), vault))
}

fn check_error(cause: EngineError) -> EngineError {
    let message = match cause.message.as_str() {
        "Azure refused this key for this endpoint." | "OpenRouter refused this key." => "The provider refused this key.",
        "ElevenLabs refused its key. Check the key and its Text to Speech access." => "ElevenLabs refused Text to Speech access.",
        "Azure answered HTTP 402." | "OpenRouter answered HTTP 402." | "ElevenLabs answered HTTP 402." => {
            "The provider requires payment for this key."
        }
        "Azure answered HTTP 429." | "OpenRouter answered HTTP 429." | "ElevenLabs answered HTTP 429." => {
            "The provider rate-limited the check."
        }
        msg if msg.starts_with("Azure could not be reached")
            || msg.starts_with("OpenRouter could not be reached")
            || msg.starts_with("ElevenLabs could not be reached") =>
        {
            "Could not reach the provider."
        }
        _ => "The provider could not confirm access.",
    };
    EngineError::invalid(message)
}

async fn verify_saved(
    paths: &Paths,
    expected: pb::VaultPool,
    id: String,
    check: impl AsyncFnOnce(&str, &str, &str) -> Result<(), EngineError>,
) -> Result<pb::Vault, EngineError> {
    let source = paths.clone();
    let snapshot = expected.clone();
    let key_id = id.clone();
    let key = blocking("read saved key", move || {
        let _guard = lock();
        saved_key(&source, &snapshot, &key_id).map(|(key, _)| key)
    })
    .await?;

    let result = check(&expected.provider_id, &expected.endpoint, key.expose())
        .await
        .map_err(check_error);
    let source = paths.clone();
    blocking("confirm saved key", move || {
        let _guard = lock();
        let (current, mut vault) = saved_key(&source, &expected, &id)?;
        // A replacement may have the same mask and modification time.
        if current.expose() != key.expose() {
            return Err(selection_changed());
        }
        result?;
        answer(&source, &mut vault)
    })
    .await
}

#[cfg(test)]
fn change(paths: &Paths, update: pb::ChangeVaultPool, commit: bool) -> Result<pb::Vault, EngineError> {
    change_observed(paths, update, commit, &mut None)
}

fn save_action(action: &Action) -> Option<&pb::SetVaultKey> {
    match action {
        Action::Save(save)
        | Action::Checked(pb::CheckedVaultEdit {
            action: Some(Edit::Save(save)),
            ..
        })
        | Action::ReviewedEdit(pb::ReviewedVaultEdit {
            action: Some(Reviewed::Save(save)),
            ..
        }) => Some(save),
        _ => None,
    }
}

fn provider_save(update: &pb::ChangeVaultPool) -> Option<&pb::SetVaultKey> {
    if !matches!(update.provider_id.as_str(), AZURE | OPENROUTER_ID | ELEVENLABS) {
        return None;
    }
    save_action(update.action.as_ref()?)
}

fn change_observed(
    paths: &Paths,
    update: pb::ChangeVaultPool,
    commit: bool,
    observed: &mut Option<(StoredKey, Option<Pool>)>,
) -> Result<pb::Vault, EngineError> {
    let _guard = lock();
    let observe_pool = provider_save(&update).is_some_and(|save| save.key_id.is_empty() || !save.value.trim().is_empty());
    let action = update.action.ok_or_else(|| EngineError::invalid("Choose a key action."))?;
    let mut vault = parsed(paths)?.ok_or_else(|| EngineError::invalid("The Vault file is damaged."))?;
    // Keep the actual stored list before substituting safe display names.
    let raw = if observe_pool {
        runtime_pool(&vault, &update.provider_id, &update.endpoint)?.cloned()
    } else {
        edit_pool(&vault, &update.provider_id, &update.endpoint)?;
        None
    };
    let current = Primaries::read(paths, &mut vault);
    let active = current.original(&update.provider_id, &update.endpoint);
    if let Some(save) = save_action(&action) {
        vault.check_fields(&current, save.name.trim(), save.value.trim(), active.is_some_and(speech_owner))?;
    }
    let index = vault
        .pools
        .iter()
        .position(|p| p.provider_id == update.provider_id && p.endpoint == update.endpoint);
    let changed = || EngineError::not_found("This provider changed. Refresh the Vault and try again.");
    if let Some(primary) = active {
        let full = stored_count(&vault) >= VAULT_KEYS_MAX;
        let mut pool = match index {
            Some(i) => vault.pools.remove(i),
            None => Pool::new(update.provider_id, update.endpoint),
        };
        // An edit's previous name and timestamp cannot detect a new original,
        // a change to another backup or a priority move during the probe.
        if observe_pool {
            let snapshot = (primary.clone(), raw);
            if !commit {
                *observed = Some(snapshot);
            } else if observed.as_ref().is_some_and(|before| *before != snapshot) {
                return Err(selection_changed());
            }
        }
        if let Action::RemoveCustom(expected) = action {
            let at = vault
                .keys
                .iter()
                .position(|key| is_owners(key) && key.key_id == pool.provider_id)
                .ok_or_else(changed)?;
            let ids: HashSet<_> = expected.keys.iter().map(|key| key.key_id.as_str()).collect();
            if !bastion_protocol::ids::is_valid_id(&pool.provider_id)
                || ids.len() != pool.backups.len() + 1
                || pool.listed(&primary.name, Some(primary)) != expected
                || has_backups(&vault, &pool.provider_id)
            {
                return Err(changed());
            }
            vault.keys.remove(at);
        } else {
            pool.apply(primary, action, full)?;
            vault.pools.push(pool);
        }
    } else {
        let name = current.inactive(&update.provider_id, &update.endpoint).ok_or_else(changed)?;
        let i = index.ok_or_else(changed)?;
        let action = match action {
            Action::Checked(edit) => vault.pools[i].checked(None, edit)?,
            Action::ReviewedEdit(edit) => vault.pools[i].reviewed(name, None, edit)?,
            other => other,
        };
        let Action::RemoveInactiveId(id) = action else {
            return Err(changed());
        };
        vault.pools[i].remove_backup(&id)?;
        if vault.pools[i].backups.is_empty() {
            vault.pools.remove(i);
        }
    }
    if !commit {
        return Ok(pb::Vault::default());
    }
    write(paths, &vault)?;
    answer(paths, &mut vault)
}

fn configure(paths: &Paths, setup: pb::ConfigureElevenLabs) -> Result<pb::Vault, EngineError> {
    let settings = setup
        .settings
        .ok_or_else(|| EngineError::invalid("Enter an ElevenLabs API key and agent ID."))?;
    let value = settings.api_key.trim();
    if value.len() > VAULT_VALUE_MAX_BYTES {
        return Err(EngineError::invalid(TOO_LONG));
    }
    let guard = lock();
    let changed = || EngineError::new(ErrorCode::FailedPrecondition, "The ElevenLabs keys changed. Refresh the Vault.");
    let mut vault = parsed(paths)?.ok_or_else(changed)?;
    Primaries::read(paths, &mut vault);
    if vault
        .pools
        .iter()
        .any(|pool| pool.provider_id == ELEVENLABS && !pool.endpoint.is_empty())
    {
        return Err(changed());
    }
    let actual = if let Some(pool) = edit_pool(&vault, ELEVENLABS, "").map_err(|_| changed())? {
        if pool.backups.iter().any(|key| !voice::is_token(key.value.expose())) {
            return Err(changed());
        }
        let masked = pool.listed(ELEVENLABS_NAME, None);
        (!masked.keys.is_empty()).then_some(masked)
    } else {
        None
    };
    if actual != setup.inactive {
        return Err(changed());
    }
    check_primary(&vault, ELEVENLABS, "", value)?;
    voice::configure_from_vault(&guard, paths, &settings)?;
    answer(paths, &mut vault)
}

impl Engine {
    /// ChangeVaultPool already requires a current Mac approver. Setup also needs the local socket.
    pub(crate) async fn configure_elevenlabs(
        &self,
        update: pb::ChangeVaultPool,
        caller: &bastion_term::registry::Caller,
    ) -> Result<pb::Vault, EngineError> {
        if !caller.local || caller.device_id == bastion_net::devices::CLI_DEVICE_ID {
            return Err(EngineError::new(ErrorCode::FailedPrecondition, "Set up ElevenLabs on this Mac."));
        }
        let Some(Action::ConfigureElevenlabs(setup)) = update.action else {
            return Err(EngineError::invalid("Choose ElevenLabs setup."));
        };
        if update.provider_id != ELEVENLABS || !update.endpoint.is_empty() {
            return Err(EngineError::invalid("Choose the ElevenLabs provider."));
        }
        let paths = self.paths().clone();
        blocking("configure ElevenLabs", move || configure(&paths, setup)).await
    }

    pub(crate) async fn change_vault_pool(&self, update: pb::ChangeVaultPool) -> Result<pb::Vault, EngineError> {
        if let Some(Action::ReplaceOriginal(request)) = update.action {
            let paths = self.paths().clone();
            return blocking("replace original key", move || {
                original::replace(&paths, &update.provider_id, &update.endpoint, request)
            })
            .await;
        }
        if let Some(Action::ConfigureProvider(mut request)) = update.action {
            let set = request.settings.take().ok_or_else(selection_changed)?;
            let previous = request.active.as_ref().map_or("", |pool| &pool.endpoint);
            if update.provider_id != set.provider_id || update.endpoint != previous {
                return Err(selection_changed());
            }
            return provider::save_provider(self.paths(), set, Some(request)).await;
        }
        if let Some(Action::Verify(request)) = update.action {
            let Some(pool) = request.expected else {
                return Err(selection_changed());
            };
            if pool.provider_id != update.provider_id || pool.endpoint != update.endpoint {
                return Err(selection_changed());
            }
            return verify_saved(self.paths(), pool, request.key_id, voice_providers::check_backup).await;
        }
        change_keys(self.paths(), update, voice_providers::refresh_azure_models).await
    }
}

async fn change_keys(
    paths: &Paths,
    update: pb::ChangeVaultPool,
    refresh: impl AsyncFnOnce(Paths, String),
) -> Result<pb::Vault, EngineError> {
    change_with_probe(paths, update, voice_providers::check_backup, refresh).await
}

async fn change_with_probe(
    paths: &Paths,
    update: pb::ChangeVaultPool,
    probe: impl AsyncFnOnce(&str, &str, &str) -> Result<(), EngineError>,
    refresh: impl AsyncFnOnce(Paths, String),
) -> Result<pb::Vault, EngineError> {
    let save = provider_save(&update)
        .map(|save| save.value.trim())
        .filter(|value| !value.is_empty());
    // A successful change verifies the previous order and accepts RemoveId only on the active pool.
    let changes_order = match &update.action {
        Some(Action::Order(order)) | Some(Action::CheckedOrder(pb::CheckedVaultOrder { order: Some(order), .. })) => {
            order.previous_ids != order.key_ids
        }
        Some(Action::RemoveId(_))
        | Some(Action::Checked(pb::CheckedVaultEdit {
            action: Some(Edit::RemoveId(_)),
            ..
        }))
        | Some(Action::ReviewedEdit(pb::ReviewedVaultEdit {
            action: Some(Reviewed::RemoveId(_)),
            ..
        })) => true,
        _ => false,
    };
    let mut observed = None;
    if let Some(value) = save {
        // Validate the resource against the host before connecting. Recheck under the write lock afterwards.
        let paths = paths.clone();
        let check = update.clone();
        observed = blocking("check key", move || {
            let mut observed = None;
            change_observed(&paths, check, false, &mut observed)?;
            Ok(observed)
        })
        .await?;
        probe(&update.provider_id, &update.endpoint, value).await.map_err(|error| {
            if matches!(update.action, Some(Action::ReviewedEdit(_))) {
                check_error(error)
            } else {
                error
            }
        })?;
    }
    let discover = (update.provider_id == AZURE && (changes_order || save.is_some())).then(|| update.endpoint.clone());
    let target = paths.clone();
    let reply = blocking("change key order", move || change_observed(&target, update, true, &mut observed)).await?;
    if let Some(endpoint) = discover {
        refresh(paths.clone(), endpoint).await;
    }
    Ok(reply)
}

/// A rejection before any response stream starts. Do not retry transport errors or accepted work.
pub(crate) fn key_refused(status: u16) -> bool {
    matches!(status, 401 | 402 | 403 | 429)
}

// Only an absent pool means "use the original alone". A partial order could
// otherwise leave a single backup that some callers mistake for the original.
fn runtime_pool<'a>(vault: &'a VaultFile, provider: &str, endpoint: &str) -> Result<Option<&'a Pool>, EngineError> {
    // The order also contains the original. Bound both arrays before building the ID sets.
    if selected(vault, provider, endpoint).is_some_and(|p| p.backups.len() > VAULT_KEYS_MAX || p.order.len() > VAULT_KEYS_MAX + 1) {
        return Err(selection_changed());
    }
    edit_pool(vault, provider, endpoint)
}

/// The first version stored Speech as a named Vault entry, with a region on each secret.
/// Never strip a region and forward the remaining key to a different resource.
pub(crate) fn legacy_speech_keys(paths: &Paths, region: &str, primary: &str) -> Result<Vec<Secret>, EngineError> {
    let _guard = lock();
    let vault = read(paths)?;
    if !voice_providers::legacy_speech_enabled(paths) {
        return Err(EngineError::invalid("The Azure Speech provider changed. Start again."));
    }
    if !voice::is_token(primary) {
        return Err(EngineError::invalid("Use region:key for the original Azure Speech key."));
    }
    // The legacy lookup is by name alone, even if the other row names a different region.
    let mut owners = vault.keys.iter().filter(|key| speech_owner(key));
    let owner = owners.next();
    if owners.next().is_some() {
        return Err(selection_changed());
    }
    let owner = owner
        .filter(|key| speech_parts(key.value.expose()) == Some((region, primary)))
        .ok_or_else(|| EngineError::invalid("The Azure Speech key changed. Start again."))?;
    if owner.value.expose().len() > VAULT_VALUE_MAX_BYTES {
        return Err(selection_changed());
    }
    let Some(pool) = runtime_pool(&vault, &owner.key_id, "")? else {
        return Ok(vec![Secret::new(primary.to_owned())]);
    };
    let mut seen = HashSet::new();
    let mut keys = Vec::new();
    for (_, _, entry) in pool.entries(Some(owner)) {
        let value = entry.value.expose();
        let Some((target, key)) = value.split_once(':') else {
            continue;
        };
        if target != region {
            continue;
        }
        if value.len() > VAULT_VALUE_MAX_BYTES || !voice::is_token(key) {
            return Err(selection_changed());
        }
        if seen.insert(key) {
            keys.push(Secret::new(key.to_owned()));
        }
    }
    Ok(keys)
}

pub(crate) fn ordered_keys(paths: &Paths, provider: &str, endpoint: &str, primary: &str) -> Result<Vec<Secret>, EngineError> {
    ordered_keys_locked(&lock(), paths, provider, endpoint, primary)
}

pub(crate) fn ordered_keys_locked(
    _guard: &MutexGuard<'_, ()>,
    paths: &Paths,
    provider: &str,
    endpoint: &str,
    primary: &str,
) -> Result<Vec<Secret>, EngineError> {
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
    if !still_current || provider_name(provider, endpoint).is_none() || primary.len() > VAULT_VALUE_MAX_BYTES || !voice::is_token(primary) {
        return Err(EngineError::invalid("The provider key changed. Start again."));
    }
    let original = stored(PRIMARY, "", primary);
    let Some(pool) = runtime_pool(&vault, provider, endpoint)? else {
        return Ok(vec![original.value]);
    };
    for backup in &pool.backups {
        let value = backup.value.expose();
        if value.len() > VAULT_VALUE_MAX_BYTES || !voice::is_token(value) {
            return Err(selection_changed());
        }
    }
    let mut seen = HashSet::new();
    let keys: Vec<_> = pool
        .entries(Some(&original))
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
mod e3851_tests {
    use super::*;

    type TestResult = Result<(), Box<dyn std::error::Error>>;

    fn save(id: &str, name: &str, value: &str) -> pb::SetVaultKey {
        pb::SetVaultKey {
            key_id: id.into(),
            name: name.into(),
            value: value.into(),
        }
    }

    #[test]
    fn e4483_embedded_credentials_use_the_original_scalar_count() {
        for first in ['a', 'é'] {
            let token: String = std::iter::once(first).chain(new_id().chars()).take(VAULT_MASK_MIN_CHARS).collect();
            let upper = token.to_uppercase();
            assert!(matches_value(&format!("Work {upper}"), &token));
            assert!(matches_value(&format!("{upper} •"), &token));
            assert!(matches_value(&format!("({upper})"), &token));
            let short: String = token.chars().take(VAULT_MASK_MIN_CHARS - 1).collect();
            assert!(matches_value(&format!(" {} ", short.to_uppercase()), &short));
            assert!(!matches_value(&format!("Work {short}"), &short));
            assert!(!matches_value(&short, &token));
        }
        assert!(!matches_value("Work", ""));
    }

    #[test]
    fn e4483_both_edits_and_new_labels_protect_original_and_backup_tokens() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let part = new_id();
        let custom = format!("Work {part}");
        let (shown, _) = set_key(&paths, &save("", &custom, &format!("other:{part}")))?;
        assert!(shown.keys[2].name == custom);
        let original = new_id();
        let backup = new_id();
        let speech = voice_providers::LEGACY_AZURE_KEY;
        let (shown, _) = set_key(&paths, &save("", speech, &format!("area1:{original}")))?;
        let id = &shown.keys[3].key_id;
        let edit = |fields| {
            let command = pb::ChangeVaultPool {
                provider_id: id.clone(),
                action: Some(Action::Save(fields)),
                ..Default::default()
            };
            change(&paths, command, true)
        };
        let saved = edit(save("", "Spare", &format!("area1:{backup}")))?;
        let second = &saved.pools[1].keys[1].key_id;
        let before = std::fs::read(paths.vault_file())?;
        let next = new_id();
        for fields in [
            save("", &format!("Desk {next}"), &next),
            save("", &format!("{backup} phone"), &new_id()),
            save(id, "", &format!("area1:{part}")),
            save(id, &format!("Old {original}"), &new_id()),
        ] {
            assert!(matches!(set_key(&paths, &fields), Err(error) if error == invalid_entry()));
        }
        for fields in [
            save("", &format!("Second {next}"), &format!("area1:{next}")),
            save(PRIMARY, &format!("{backup} work"), ""),
            save(second, &format!("Desk {original}"), ""),
            save(second, "Renamed", &format!("area1:{part}")),
        ] {
            assert!(matches!(edit(fields), Err(error) if error == invalid_entry()));
        }
        assert!(std::fs::read(paths.vault_file())? == before);
        let updated = edit(save(second, "Travel", &format!("area1:{next}")))?;
        assert!(updated.pools[1].keys[1].name == "Travel");
        Ok(())
    }

    #[test]
    fn e4483_old_owner_and_pool_labels_get_stable_aliases_without_rewriting() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let original = new_id();
        let backup = new_id();
        let mut active = Pool::new(id.clone(), String::new());
        active.primary_name = format!("Home {backup}");
        let second = stored(&new_id(), &format!("{original} office"), &backup);
        active.order.push(second.key_id.clone());
        active.backups.push(second);
        let owner = stored(&id, &format!("Old {} label", original.to_uppercase()), &original);
        write(
            &paths,
            &VaultFile {
                keys: vec![owner],
                pools: vec![active],
            },
        )?;
        let before = std::fs::read(paths.vault_file())?;
        let shown = listed(&paths)?;
        let group = &shown.pools[0];
        assert!(shown.keys[2].name.starts_with("Private key ") && group.name == shown.keys[2].name);
        assert!(
            group
                .keys
                .iter()
                .all(|row| row.name.starts_with("Private key ") && row.r#use == group.name)
        );
        assert!(group.keys[0].name != group.keys[1].name);
        assert!(group.keys[0].masked == masked_text(&original) && group.keys[1].masked == masked_text(&backup));
        assert!(listed(&paths)? == shown);
        assert!(std::fs::read(paths.vault_file())? == before);
        Ok(())
    }

    #[test]
    fn e4236_speech_credentials_and_public_names_cannot_collide_in_either_direction() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let label = new_id();
        let original = new_id();
        let backup = new_id();
        let speech = voice_providers::LEGACY_AZURE_KEY;
        // A colon in an unrelated custom value has no special meaning.
        let (custom, _) = set_key(&paths, &save("", &label, &format!("other:{label}")))?;
        assert!(custom.keys[2].name == label);
        assert!(set_key(&paths, &save("", speech, &format!("area1:{label}"))).is_err());
        let (shown, _) = set_key(&paths, &save("", speech, &format!("area1:{original}")))?;
        let id = &shown.keys[3].key_id;
        let edit = |fields| pb::ChangeVaultPool {
            provider_id: id.clone(),
            action: Some(Action::Save(fields)),
            ..Default::default()
        };
        let before = std::fs::read(paths.vault_file())?;
        assert!(set_key(&paths, &save(id, "", &format!("area1:{label}"))).is_err());
        assert!(set_key(&paths, &save("", &original, &new_id())).is_err());
        for fields in [
            save("", &backup.to_uppercase(), &format!("area1:{backup}")),
            save("", "Second", &format!("area1:{label}")),
            save(PRIMARY, &original, ""),
        ] {
            let command = edit(fields);
            let Err(cause) = change(&paths, command.clone(), true) else {
                return Err("accepted a conflicting Speech label".into());
            };
            assert_eq!(cause.message, invalid_entry().message);
            let debug = format!("{command:?} {cause:?}").to_lowercase();
            assert!(!debug.contains(&original) && !debug.contains(&backup) && !debug.contains(&label));
        }
        assert!(std::fs::read(paths.vault_file())? == before);
        change(&paths, edit(save("", "Second", &format!("area1:{backup}"))), true)?;
        assert!(set_key(&paths, &save("", &backup, &new_id())).is_err());
        assert!(change(&paths, edit(save(PRIMARY, &backup, "")), true).is_err());
        Ok(())
    }

    #[test]
    fn e3851_replacement_preserves_priority_and_can_repair_a_stranded_list() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let original = stored(&id, voice_providers::LEGACY_AZURE_KEY, &format!("area1:{}", new_id()));
        let mut pool = Pool::new(id.clone(), String::new());
        pool.apply(&original, Action::Save(save(PRIMARY, "First account", "")), false)?;
        let backup = new_id();
        pool.apply(&original, Action::Save(save("", "Preferred", &format!("area1:{backup}"))), false)?;
        pool.order.reverse();
        write(
            &paths,
            &VaultFile {
                keys: vec![original],
                pools: vec![pool.clone()],
            },
        )?;
        let before = std::fs::read(paths.vault_file())?;
        for value in [format!("area2:{}", new_id()), new_id(), "area1:".into(), "area1:bad value".into()] {
            let Err(error) = set_key(&paths, &save(&id, "", &value)) else {
                return Err("accepted an incompatible original".into());
            };
            assert_eq!(error.code, ErrorCode::InvalidArgument);
            assert!(!error.message.contains("area") && !error.message.contains(&value));
            assert!(std::fs::read(paths.vault_file())? == before);
        }
        for repair in [false, true] {
            if repair {
                let mut old = read(&paths)?;
                old.keys[0].value = Secret::new(format!("area2:{}", new_id()));
                write(&paths, &old)?;
            }
            let next = new_id();
            set_key(&paths, &save(&id, "", &format!("area1:{next}")))?;
            let updated = read(&paths)?;
            assert!(updated.pools.as_slice() == std::slice::from_ref(&pool));
            let keys = legacy_speech_keys(&paths, "area1", &next)?;
            assert_eq!(keys.len(), 2);
            assert!(keys[0].expose() == backup && keys[1].expose() == next);
        }
        Ok(())
    }

    #[test]
    fn e3851_checks_the_new_name_and_only_remaining_speech_alternatives() -> TestResult {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let original = stored(&id, "Other service", &new_id());
        let mut pool = Pool::new(id.clone(), String::new());
        pool.apply(
            &original,
            Action::Save(save("", "Compatible", &format!("area1:{}", new_id()))),
            false,
        )?;
        pool.apply(&original, Action::Save(save("", "Other", &new_id())), false)?;
        let mut backups = pool.backups.iter().map(|key| key.key_id.clone()).collect::<Vec<_>>();
        write(
            &paths,
            &VaultFile {
                keys: vec![original],
                pools: vec![pool],
            },
        )?;
        set_key(&paths, &save(&id, "", &new_id()))?;
        let rename = save(&id, "  AZURE speech  ", &format!("area1:{}", new_id()));
        let before = std::fs::read(paths.vault_file())?;
        assert!(set_key(&paths, &rename).is_err());
        assert!(std::fs::read(paths.vault_file())? == before);
        let remove = |key| {
            change(
                &paths,
                pb::ChangeVaultPool {
                    provider_id: id.clone(),
                    action: Some(Action::RemoveId(key)),
                    ..Default::default()
                },
                true,
            )
        };
        remove(backups.pop().ok_or("missing incompatible backup")?)?;
        set_key(&paths, &rename)?;
        assert!(set_key(&paths, &save(&id, "", &format!("area2:{}", new_id()))).is_err());
        remove(backups.pop().ok_or("missing compatible backup")?)?;
        let next = new_id();
        set_key(&paths, &save(&id, "", &format!("area2:{next}")))?;
        assert_eq!(legacy_speech_keys(&paths, "area2", &next)?.len(), 1);
        remove_key(&paths, &id)?;
        Ok(())
    }
}

#[cfg(test)]
mod e3152_tests {
    use super::*;

    fn pool(provider: &str, endpoint: &str) -> Pool {
        let mut pool = Pool::new(provider.into(), endpoint.into());
        for label in ["First", "Second"] {
            let id = new_id();
            pool.backups.push(stored(&id, label, &new_id()));
            pool.order.push(id);
        }
        pool.order.reverse();
        pool
    }

    fn request(provider: &str, endpoint: &str, action: Action) -> pb::ChangeVaultPool {
        pb::ChangeVaultPool {
            provider_id: provider.into(),
            endpoint: endpoint.into(),
            action: Some(action),
        }
    }

    fn azure(paths: &Paths, endpoint: &str, key: &str) -> Result<(), Box<dyn std::error::Error>> {
        let settings = serde_json::json!({"azure": {"endpoint": endpoint, "key": key, "region": "test", "set_ms": 1}});
        voice::write_state_file(paths, &paths.voice_providers_file(), &serde_json::to_vec(&settings)?)?;
        Ok(())
    }

    const RESOURCE: &str = "https://first.example.com";

    #[test]
    fn e4660_edits_require_one_complete_active_or_inactive_list() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let target = pool(AZURE, RESOURCE);
        let key = &target.backups[0];
        let checked = |action| {
            Action::Checked(pb::CheckedVaultEdit {
                previous_name: key.name.clone(),
                previous_set_ms: key.set_ms,
                action: Some(action),
            })
        };
        for active in [true, false] {
            azure(&paths, if active { RESOURCE } else { "https://other.example.com" }, &new_id())?;
            let actions = if active {
                vec![
                    checked(Edit::Save(pb::SetVaultKey {
                        key_id: key.key_id.clone(),
                        name: "Updated".into(),
                        value: String::new(),
                    })),
                    checked(Edit::RemoveId(key.key_id.clone())),
                    Action::RemoveId(key.key_id.clone()),
                ]
            } else {
                vec![
                    checked(Edit::RemoveInactiveId(key.key_id.clone())),
                    Action::RemoveInactiveId(key.key_id.clone()),
                ]
            };
            for damage in ["duplicate", "owner", "missing", "repeated", "broken"] {
                let mut vault = VaultFile {
                    keys: vec![],
                    pools: vec![target.clone()],
                };
                match damage {
                    "duplicate" => vault.pools.push(target.clone()),
                    "owner" => vault.keys.push(stored(AZURE, "Other", &new_id())),
                    "missing" => vault.pools[0].order.retain(|id| id != &target.backups[1].key_id),
                    "repeated" => vault.pools[0].order.push(key.key_id.clone()),
                    _ => {}
                }
                write(&paths, &vault)?;
                if damage == "broken" {
                    std::fs::write(paths.vault_file(), b"[")?;
                }
                let before = std::fs::read(paths.vault_file())?;
                for action in &actions {
                    assert!(change(&paths, request(AZURE, RESOURCE, action.clone()), true).is_err());
                    assert!(std::fs::read(paths.vault_file())? == before);
                }
            }
        }
        Ok(())
    }

    #[test]
    fn e4660_a_duplicate_owner_cannot_authorize_a_custom_edit_or_removal() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let mut vault = VaultFile {
            keys: vec![stored(&id, "Service", &new_id()), stored(&id, "Other", &new_id())],
            pools: vec![],
        };
        let rename = pb::SetVaultKey {
            key_id: id.clone(),
            name: "New name".into(),
            value: new_id(),
        };
        for with_backups in [false, true] {
            if with_backups {
                vault.pools.push(pool(&id, ""));
            }
            write(&paths, &vault)?;
            let before = std::fs::read(paths.vault_file())?;
            let shown = listed(&paths)?.pools.remove(0);
            assert!(change(&paths, request(&id, "", Action::RemoveCustom(shown)), true).is_err());
            assert!(set_key(&paths, &rename).is_err());
            assert!(remove_key(&paths, &id).is_err());
            assert!(std::fs::read(paths.vault_file())? == before);
        }
        vault.keys.pop();
        write(&paths, &vault)?;
        let shown = set_key(&paths, &rename)?.0.pools.remove(0);
        assert!(
            change(&paths, request(&id, "", Action::RemoveCustom(shown)), true)?
                .pools
                .is_empty()
        );
        Ok(())
    }

    #[test]
    fn e4660_recover_a_bad_backup_even_with_an_unrelated_ambiguous_resource() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let original = new_id();
        azure(&paths, RESOURCE, &original)?;
        let other = pool(AZURE, "https://other.example.com");
        let mut target = sized_pool(AZURE, RESOURCE, VAULT_KEYS_MAX + 1);
        let broken = &mut target.backups[0];
        broken.value = Secret::new("x".repeat(VAULT_VALUE_MAX_BYTES + 1));
        let remove = Action::Checked(pb::CheckedVaultEdit {
            previous_name: broken.name.clone(),
            previous_set_ms: broken.set_ms,
            action: Some(Edit::RemoveId(broken.key_id.clone())),
        });
        write(
            &paths,
            &VaultFile {
                keys: vec![],
                pools: vec![other.clone(), target, other.clone()],
            },
        )?;
        assert!(ordered_keys(&paths, AZURE, RESOURCE, &original).is_err());
        change(&paths, request(AZURE, RESOURCE, remove), true)?;
        assert_eq!(ordered_keys(&paths, AZURE, RESOURCE, &original)?.len(), VAULT_KEYS_MAX + 1);
        let remaining = read(&paths)?;
        assert!(remaining.pools[0] == other && remaining.pools[1] == other);
        Ok(())
    }

    #[test]
    fn e4660_elevenlabs_setup_requires_a_unique_owner() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        write(
            &paths,
            &VaultFile {
                keys: vec![stored(ELEVENLABS, "Other", &new_id())],
                pools: vec![],
            },
        )?;
        let before = std::fs::read(paths.vault_file())?;
        let setup = pb::ConfigureElevenLabs {
            settings: Some(pb::SetVoiceKey {
                api_key: new_id(),
                agent_id: new_id(),
            }),
            inactive: None,
        };
        assert!(configure(&paths, setup).is_err());
        assert!(!paths.voice_file().try_exists()? && std::fs::read(paths.vault_file())? == before);
        Ok(())
    }

    #[test]
    fn e4627_legacy_speech_needs_one_name_and_one_owner_id() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let original = new_id();
        let backup = new_id();
        let name = voice_providers::LEGACY_AZURE_KEY;
        let value = format!("area1:{original}");
        let mut active = pool(&id, "");
        active.backups[0].value = Secret::new(format!("area1:{backup}"));
        active.backups[1].value = Secret::new(format!("area2:{}", new_id()));
        let mut vault = VaultFile {
            keys: vec![stored(&id, &name.to_ascii_lowercase(), &value)],
            pools: vec![active],
        };
        let load = || legacy_speech_keys(&paths, "area1", &original);
        for extra in [
            stored(&new_id(), name, &format!("area2:{}", new_id())),
            stored(&new_id(), name, &value),
            stored(&id, "Other", &new_id()),
        ] {
            vault.keys.push(extra);
            for _ in 0..2 {
                write(&paths, &vault)?;
                let before = std::fs::read(paths.vault_file())?;
                assert!(load() == Err(selection_changed()));
                assert!(std::fs::read(paths.vault_file())? == before);
                vault.keys.reverse();
            }
            vault.keys.truncate(1);
        }
        // Damage in an unrelated row cannot take this owner off line.
        vault.keys.push(stored(OPENROUTER_ID, "Other", &new_id()));
        write(&paths, &vault)?;
        let keys = load()?;
        assert!(keys.len() == 2 && keys[0].expose() == backup && keys[1].expose() == original);
        assert!(legacy_speech_keys(&paths, "area2", &original).is_err());
        assert!(legacy_speech_keys(&paths, "area1", &backup).is_err());
        vault.pools.clear();
        for bad in [String::new(), PRIMARY.into(), id.replace("-4", "-1")] {
            vault.keys[0].key_id = bad;
            write(&paths, &vault)?;
            assert!(load() == Err(selection_changed()));
        }
        Ok(())
    }

    #[test]
    fn e4627_only_the_colliding_builtin_rejects_its_priority_list() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let original = new_id();
        let providers = serde_json::json!({
            "azure": {"endpoint": RESOURCE, "key": original, "region": "test", "set_ms": 1},
            "openrouter": {"key": original, "set_ms": 1}
        });
        voice::write_state_file(&paths, &paths.voice_providers_file(), &serde_json::to_vec(&providers)?)?;
        let voice = serde_json::json!({"api_key": original, "agent_id": new_id()});
        voice::write_state_file(&paths, &paths.voice_file(), &serde_json::to_vec(&voice)?)?;
        let services = [(AZURE, RESOURCE), (OPENROUTER_ID, ""), (ELEVENLABS, "")];
        for (collision, target) in services {
            let mut vault = VaultFile {
                keys: vec![stored(collision, "Other", &new_id())],
                pools: vec![],
            };
            write(&paths, &vault)?;
            assert!(ordered_keys(&paths, collision, target, &original) == Err(selection_changed()));
            vault.pools = services.map(|(provider, endpoint)| pool(provider, endpoint)).into();
            write(&paths, &vault)?;
            let before = std::fs::read(paths.vault_file())?;
            for active in &vault.pools {
                let keys = ordered_keys(&paths, &active.provider_id, &active.endpoint, &original);
                if active.provider_id == collision {
                    assert!(keys == Err(selection_changed()));
                } else {
                    let keys = keys?;
                    assert!(
                        keys.len() == 3
                            && keys[0] == active.backups[1].value
                            && keys[1] == active.backups[0].value
                            && keys[2].expose() == original
                    );
                }
            }
            assert!(std::fs::read(paths.vault_file())? == before);
        }
        Ok(())
    }

    #[test]
    fn e4479_legacy_speech_uses_each_exact_token_at_its_first_priority() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let suffix = new_id();
        let original = format!("a{suffix}");
        let backup = format!("A{suffix}");
        let mut active = pool(&id, "");
        for entry in &mut active.backups {
            entry.value = Secret::new(format!("area1:{backup}"));
        }
        let duplicate = new_id();
        active.backups.push(stored(&duplicate, "Third", &format!("area1:{original}")));
        active.order.insert(1, duplicate);
        let mut vault = VaultFile {
            keys: vec![stored(&id, voice_providers::LEGACY_AZURE_KEY, &format!("area1:{original}"))],
            pools: vec![active],
        };
        for (first, last) in [(&backup, &original), (&original, &backup)] {
            write(&paths, &vault)?;
            let before = std::fs::read(paths.vault_file())?;
            let keys = legacy_speech_keys(&paths, "area1", &original)?;
            assert!(keys.len() == 2 && keys[0].expose() == first && keys[1].expose() == last);
            assert!(std::fs::read(paths.vault_file())? == before);
            vault.pools[0].order.reverse();
        }
        Ok(())
    }

    #[test]
    fn e4479_legacy_speech_checks_the_complete_stored_value_in_its_region_only() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let at_limit: String = new_id().chars().cycle().take(VAULT_VALUE_MAX_BYTES - "area1:".len()).collect();
        let over = format!("{at_limit}x");
        let mut vault = VaultFile {
            keys: vec![stored(&id, voice_providers::LEGACY_AZURE_KEY, &format!("area1:{at_limit}"))],
            pools: vec![],
        };
        write(&paths, &vault)?;
        let keys = legacy_speech_keys(&paths, "area1", &at_limit)?;
        assert!(keys.len() == 1 && keys[0].expose() == at_limit);
        vault.keys[0].value = Secret::new(format!("area1:{over}"));
        write(&paths, &vault)?;
        assert!(legacy_speech_keys(&paths, "area1", &over) == Err(selection_changed()));

        let original = new_id();
        vault.keys[0].value = Secret::new(format!("area1:{original}"));
        let mut active = pool(&id, "");
        active.backups[0].value = Secret::new(format!("area2:{over}"));
        active.backups[1].value = Secret::new(format!("area1:{at_limit}"));
        vault.pools.push(active);
        write(&paths, &vault)?;
        let keys = legacy_speech_keys(&paths, "area1", &original)?;
        assert!(keys.len() == 2 && keys[0].expose() == at_limit && keys[1].expose() == original);
        for invalid in [String::new(), format!(" {}", new_id()), format!("{}\n", new_id()), over] {
            vault.pools[0].backups[1].value = Secret::new(format!("area1:{invalid}"));
            for _ in 0..2 {
                write(&paths, &vault)?;
                let before = std::fs::read(paths.vault_file())?;
                assert!(legacy_speech_keys(&paths, "area1", &original) == Err(selection_changed()));
                assert!(std::fs::read(paths.vault_file())? == before);
                vault.pools[0].order.reverse();
            }
        }
        Ok(())
    }

    #[test]
    fn e4437_rejects_damaged_backups_before_returning_any_candidates() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let original = new_id();
        let providers = serde_json::json!({
            "azure": {"endpoint": RESOURCE, "key": original, "region": "test", "set_ms": 1},
            "openrouter": {"key": original, "set_ms": 1}
        });
        voice::write_state_file(&paths, &paths.voice_providers_file(), &serde_json::to_vec(&providers)?)?;
        let voice = serde_json::json!({"api_key": original, "agent_id": new_id()});
        voice::write_state_file(&paths, &paths.voice_file(), &serde_json::to_vec(&voice)?)?;
        for (provider, endpoint) in [(AZURE, RESOURCE), (OPENROUTER_ID, ""), (ELEVENLABS, "")] {
            let load = || ordered_keys(&paths, provider, endpoint, &original);
            let mut vault = VaultFile {
                keys: vec![],
                pools: vec![pool(provider, endpoint)],
            };
            write(&paths, &vault)?;
            assert_eq!(load()?.len(), 3);
            for bad in [
                String::new(),
                format!(" {}", new_id()),
                format!("{}\n", new_id()),
                format!("{}é", new_id()),
                "a".repeat(VAULT_VALUE_MAX_BYTES + 1),
            ] {
                // The second backup is first in the saved order, then last after reversal.
                vault.pools[0].backups[1].value = Secret::new(bad);
                for _ in 0..2 {
                    write(&paths, &vault)?;
                    let before = std::fs::read(paths.vault_file())?;
                    assert!(load() == Err(selection_changed()));
                    assert!(std::fs::read(paths.vault_file())? == before);
                    vault.pools[0].order.reverse();
                }
            }
        }
        Ok(())
    }

    #[test]
    fn e4437_keeps_the_limit_inclusive_and_validates_only_the_selected_pool() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let original = new_id();
        azure(&paths, RESOURCE, &original)?;
        let mut other = pool(AZURE, "https://second.example.com");
        other.backups[0].value = Secret::new(String::new());
        let mut vault = VaultFile {
            keys: vec![],
            pools: vec![other],
        };
        let load = || ordered_keys(&paths, AZURE, RESOURCE, &original);
        write(&paths, &vault)?;
        assert_eq!(load()?.len(), 1);
        let mut active = pool(AZURE, RESOURCE);
        let max = "a".repeat(VAULT_VALUE_MAX_BYTES);
        active.backups[1].value = Secret::new(max.clone());
        active.backups[0].value = Secret::new(original.clone());
        vault.pools.push(active);
        write(&paths, &vault)?;
        let keys = load()?;
        assert!(keys.len() == 2 && keys[0].expose() == max && keys[1].expose() == original);
        Ok(())
    }

    #[test]
    fn e4242_runtime_rejects_ambiguous_orders_only_on_the_selected_resource() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let original = new_id();
        azure(&paths, RESOURCE, &original)?;
        let load = || ordered_keys(&paths, AZURE, RESOURCE, &original);
        let other = pool(AZURE, "https://second.example.com");
        let mut vault = VaultFile {
            keys: vec![],
            pools: vec![other.clone(), other],
        };
        write(&paths, &vault)?;
        let keys = load()?;
        assert!(keys.len() == 1 && keys[0].expose() == original);

        let active = pool(AZURE, RESOURCE);
        vault.pools.push(active.clone());
        write(&paths, &vault)?;
        let keys = load()?;
        assert_eq!(keys.len(), 3);
        assert!(keys[0] == active.backups[1].value && keys[1] == active.backups[0].value && keys[2].expose() == original);

        let id = active.order[0].clone();
        for order in [
            vec![id.clone()],
            vec![PRIMARY.into()],
            vec![id.clone(), id.clone(), PRIMARY.into()],
            vec![id, new_id(), PRIMARY.into()],
        ] {
            vault.pools[2].order = order;
            write(&paths, &vault)?;
            let before = std::fs::read(paths.vault_file())?;
            assert!(load().is_err());
            assert!(std::fs::read(paths.vault_file())? == before);
        }
        vault.pools[2] = active.clone();
        vault.pools.push(active);
        write(&paths, &vault)?;
        assert!(load().is_err());
        Ok(())
    }

    #[test]
    fn e4242_legacy_speech_requires_one_complete_order_before_filtering_regions() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let original = new_id();
        let backup = new_id();
        let load = || legacy_speech_keys(&paths, "area1", &original);
        let mut vault = VaultFile {
            keys: vec![stored(&id, voice_providers::LEGACY_AZURE_KEY, &format!("area1:{original}"))],
            pools: vec![],
        };
        write(&paths, &vault)?;
        let keys = load()?;
        assert!(keys.len() == 1 && keys[0].expose() == original);
        let mut active = pool(&id, "");
        active.backups[0].value = Secret::new(format!("area1:{backup}"));
        active.backups[1].value = Secret::new(format!("area2:{}", new_id()));
        vault.pools.push(active.clone());
        write(&paths, &vault)?;
        let keys = load()?;
        assert!(keys.len() == 2 && keys[0].expose() == backup && keys[1].expose() == original);

        vault.pools[0].order.remove(0);
        write(&paths, &vault)?;
        let before = std::fs::read(paths.vault_file())?;
        assert!(load().is_err());
        assert!(std::fs::read(paths.vault_file())? == before);
        vault.pools[0] = active.clone();
        vault.pools.push(active);
        write(&paths, &vault)?;
        assert!(load().is_err());
        Ok(())
    }

    fn sized_pool(provider: &str, endpoint: &str, count: usize) -> Pool {
        let mut pool = Pool::new(provider.into(), endpoint.into());
        for index in 0..count {
            let id = new_id();
            pool.backups.push(stored(&id, &format!("Alternative {index}"), &new_id()));
            pool.order.push(id);
        }
        pool.order.reverse();
        pool
    }

    #[test]
    fn e4611_runtime_and_checks_bound_backups_without_counting_the_original() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let primary = new_id();
        azure(&paths, RESOURCE, &primary)?;
        let providers = std::fs::read(paths.voice_providers_file())?;
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for count in [VAULT_KEYS_MAX, VAULT_KEYS_MAX + 1] {
            let vault = VaultFile {
                keys: vec![],
                pools: vec![sized_pool(AZURE, RESOURCE, count)],
            };
            write(&paths, &vault)?;
            let before = std::fs::read(paths.vault_file())?;
            let shown = listed(&paths)?.pools.remove(0);
            assert_eq!(shown.keys.len(), count + 1);
            let first = vault.pools[0].backups.last().ok_or("missing alternative")?;
            let at_limit = count == VAULT_KEYS_MAX;
            let keys = ordered_keys(&paths, AZURE, RESOURCE, &primary);
            if at_limit {
                let keys = keys?;
                assert_eq!(keys.len(), count + 1);
                assert!(keys[0] == first.value && keys[count].expose() == primary);
            } else {
                assert!(keys == Err(selection_changed()));
            }
            for (id, expected) in [(PRIMARY, primary.as_str()), (first.key_id.as_str(), first.value.expose())] {
                let mut calls = 0;
                let result = runtime.block_on(verify_saved(&paths, shown.clone(), id.into(), async |_, _, value| {
                    calls += 1;
                    assert!(value == expected);
                    Ok(())
                }));
                if at_limit {
                    result?;
                    assert_eq!(calls, 1);
                } else {
                    assert!(result == Err(selection_changed()));
                    assert_eq!(calls, 0);
                }
            }
            assert!(std::fs::read(paths.vault_file())? == before);
            assert!(std::fs::read(paths.voice_providers_file())? == providers);
        }
        Ok(())
    }

    #[test]
    fn e4611_oversized_pool_is_scoped_and_checked_before_legacy_region_filtering() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let primary = new_id();
        let owner = new_id();
        let mut legacy = sized_pool(&owner, "", VAULT_KEYS_MAX + 1);
        for key in &mut legacy.backups {
            key.value = Secret::new(format!("area2:{}", key.value.expose()));
        }
        let vault = VaultFile {
            keys: vec![stored(&owner, voice_providers::LEGACY_AZURE_KEY, &format!("area1:{primary}"))],
            pools: vec![legacy, sized_pool(AZURE, "https://second.example.com", VAULT_KEYS_MAX + 1)],
        };
        write(&paths, &vault)?;
        let before = std::fs::read(paths.vault_file())?;
        assert!(legacy_speech_keys(&paths, "area1", &primary) == Err(selection_changed()));
        azure(&paths, RESOURCE, &primary)?;
        let keys = ordered_keys(&paths, AZURE, RESOURCE, &primary)?;
        assert!(keys.len() == 1 && keys[0].expose() == primary);
        let shown = listed(&paths)?.pools.remove(0);
        assert!(saved_key(&paths, &shown, PRIMARY)?.0.expose() == primary);
        assert!(std::fs::read(paths.vault_file())? == before);
        Ok(())
    }

    #[tokio::test]
    async fn e4520_size_is_checked_before_probing_the_selected_key() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        for original in [true, false] {
            for length in [VAULT_VALUE_MAX_BYTES, VAULT_VALUE_MAX_BYTES + 1] {
                let candidate: String = new_id().chars().cycle().take(length).collect();
                let primary = if original { candidate.clone() } else { new_id() };
                azure(&paths, RESOURCE, &primary)?;
                let mut active = pool(AZURE, RESOURCE);
                let backup = active.backups[0].key_id.clone();
                if !original {
                    active.backups[0].value = Secret::new(candidate);
                }
                write(
                    &paths,
                    &VaultFile {
                        keys: vec![],
                        pools: vec![active],
                    },
                )?;
                let shown = listed(&paths)?.pools.remove(0);
                let at_limit = length == VAULT_VALUE_MAX_BYTES;
                assert_eq!(ordered_keys(&paths, AZURE, RESOURCE, &primary).is_ok(), at_limit);
                let (selected, other) = if original {
                    (PRIMARY, backup.as_str())
                } else {
                    (backup.as_str(), PRIMARY)
                };
                // A damaged alternative must not prevent checking an independent valid key.
                assert!(saved_key(&paths, &shown, other).is_ok());
                let mut called = false;
                let result = verify_saved(&paths, shown, selected.into(), async |_, _, value| {
                    called = true;
                    assert_eq!(value.len(), VAULT_VALUE_MAX_BYTES);
                    Ok(())
                })
                .await;
                assert_eq!(called, at_limit);
                if at_limit {
                    result?;
                } else {
                    assert!(result == Err(EngineError::invalid("The saved key is malformed.")));
                }
            }
        }
        Ok(())
    }

    fn installed(paths: &Paths) -> Result<pb::VaultPool, Box<dyn std::error::Error>> {
        azure(paths, RESOURCE, &new_id())?;
        let pool = pool(AZURE, RESOURCE);
        write(
            paths,
            &VaultFile {
                keys: vec![],
                pools: vec![pool],
            },
        )?;
        Ok(listed(paths)?.pools.remove(0))
    }

    fn e4665_edit(pool: &pb::VaultPool, action: Reviewed) -> pb::ChangeVaultPool {
        request(
            &pool.provider_id,
            &pool.endpoint,
            Action::ReviewedEdit(pb::ReviewedVaultEdit {
                expected: Some(pool.clone()),
                action: Some(action),
            }),
        )
    }

    fn e4665_save(id: &str, name: &str, value: &str) -> Reviewed {
        Reviewed::Save(pb::SetVaultKey {
            key_id: id.into(),
            name: name.into(),
            value: value.into(),
        })
    }

    #[test]
    fn e4665_only_a_complete_current_review_can_start_a_probe() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let current = change(&paths, request(AZURE, RESOURCE, Action::CheckedOrder(priority(&shown))), true)?
            .pools
            .remove(0);
        let mut partial = current.clone();
        partial.keys.pop();
        let mut downgraded = current.clone();
        downgraded.checked_edits = false;
        let mut changed = current.clone();
        changed.keys[1].set_ms += 1;
        let mut wrong = current.clone();
        wrong.endpoint = "https://other.example.com".into();
        let before = std::fs::read(paths.vault_file())?;
        for id in ["", current.keys[0].key_id.as_str()] {
            for expected in [None, Some(&shown), Some(&partial), Some(&downgraded), Some(&changed), Some(&wrong)] {
                let action = Action::ReviewedEdit(pb::ReviewedVaultEdit {
                    expected: expected.cloned(),
                    action: Some(e4665_save(id, "Updated", &new_id())),
                });
                let mut called = false;
                let mut refreshed = false;
                let reply = runtime.block_on(change_with_probe(
                    &paths,
                    request(AZURE, RESOURCE, action),
                    async |_, _, _| {
                        called = true;
                        Ok(())
                    },
                    async |_, _| refreshed = true,
                ));
                assert!(reply.is_err() && !called && !refreshed);
                assert!(std::fs::read(paths.vault_file())? == before);
            }
        }
        let mut damaged = read(&paths)?;
        let target = &mut damaged.pools[0];
        let invalid = "malformed";
        let previous = std::mem::replace(&mut target.backups[0].key_id, invalid.into());
        let entry = target.order.iter_mut().find(|id| **id == previous).ok_or("missing id")?;
        *entry = invalid.into();
        write(&paths, &damaged)?;
        let shown = listed(&paths)?.pools.remove(0);
        assert!(change(&paths, e4665_edit(&shown, Reviewed::RemoveId(invalid.into())), true).is_err());
        assert!(read(&paths)?.pools == damaged.pools);
        Ok(())
    }

    #[test]
    fn e4665_add_and_replacement_recheck_even_an_identically_masked_peer() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for adding in [true, false] {
            for during in ["order", "peer", "refused", "unchanged"] {
                let folder = tempfile::tempdir()?;
                let paths = Paths::new(folder.path());
                let shown = installed(&paths)?;
                let id = if adding { "" } else { &shown.keys[0].key_id };
                let incoming = new_id();
                let command = e4665_edit(&shown, e4665_save(id, "Updated", &incoming));
                let mut next = read(&paths)?;
                if during == "order" {
                    next.pools[0].order.swap(0, 1);
                } else if during == "peer" {
                    let peer = next.pools[0]
                        .backups
                        .iter_mut()
                        .find(|key| key.key_id == shown.keys[1].key_id)
                        .ok_or("missing peer")?;
                    let mut value = peer.value.expose().to_owned();
                    value.insert_str(value.len() / 2, &new_id());
                    peer.value = Secret::new(value);
                }
                let expected = next.pools.clone();
                let target = paths.clone();
                let mut probed = false;
                let mut refreshed = false;
                let result = runtime.block_on(change_with_probe(
                    &paths,
                    command,
                    async |provider, endpoint, candidate| {
                        assert!(provider == AZURE && endpoint == RESOURCE && candidate == incoming);
                        probed = true;
                        if during == "refused" {
                            return Err(EngineError::invalid("Private provider diagnostic"));
                        }
                        blocking("concurrent priority edit", move || {
                            let _guard = lock();
                            write(&target, &next)
                        })
                        .await
                    },
                    async |_, endpoint| refreshed = endpoint == RESOURCE,
                ));
                assert!(probed);
                if during == "unchanged" {
                    let reply = result?;
                    assert!(refreshed && reply == listed(&paths)?);
                    let current = read(&paths)?;
                    let saved = current.pools[0]
                        .backups
                        .iter()
                        .find(|key| key.name == "Updated")
                        .ok_or("missing updated key")?;
                    assert!(saved.value.expose() == incoming && (adding || saved.key_id == id));
                    assert_eq!(reply.pools[0].keys.len(), shown.keys.len() + usize::from(adding));
                } else {
                    assert!(result.is_err() && !refreshed && read(&paths)?.pools == expected);
                    if during == "peer" {
                        assert!(listed(&paths)?.pools[0] == shown);
                    } else if during == "refused" {
                        assert!(result == Err(EngineError::invalid("The provider could not confirm access.")));
                    }
                }
            }
        }
        Ok(())
    }

    #[test]
    fn e4665_only_an_active_removal_refreshes_azure() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let first = shown.keys[0].key_id.clone();
        let second = shown.keys[1].key_id.clone();
        assert!(change(&paths, e4665_edit(&shown, Reviewed::RemoveInactiveId(first.clone())), true).is_err());
        let after = runtime.block_on(observe_discovery(
            &paths,
            e4665_edit(&shown, Reviewed::RemoveId(first)),
            Some(RESOURCE),
        ))?;
        azure(&paths, "https://other.example.com", &new_id())?;
        let inactive = listed(&paths)?.inactive_pools.remove(0);
        let remove = Reviewed::RemoveInactiveId(second.clone());
        assert!(change(&paths, e4665_edit(&after.pools[0], remove.clone()), true).is_err());
        assert!(change(&paths, e4665_edit(&inactive, Reviewed::RemoveId(second)), true).is_err());
        assert!(change(&paths, e4665_edit(&inactive, e4665_save("", "New", &new_id())), false).is_err());
        let result = runtime.block_on(observe_discovery(&paths, e4665_edit(&inactive, remove), None))?;
        assert!(result.inactive_pools.is_empty());
        Ok(())
    }

    #[test]
    fn e4665_custom_review_preserves_aliases_and_membership_without_a_probe() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let owner = pb::SetVaultKey {
            name: "Service".into(),
            value: new_id(),
            ..Default::default()
        };
        let initial = set_key(&paths, &owner)?.0.pools.remove(0);
        let rename = e4665_edit(&initial, e4665_save(PRIMARY, "Personal", ""));
        let renamed = change(&paths, rename, true)?.pools.remove(0);
        let add = e4665_save("", "Office", &new_id());
        assert!(change(&paths, e4665_edit(&initial, add.clone()), true).is_err());
        assert!(change(&paths, e4665_edit(&renamed, e4665_save(&new_id(), "Other", &new_id())), true).is_err());
        assert!(change(&paths, e4665_edit(&renamed, e4665_save("", &owner.value, &new_id())), true).is_err());
        let mut called = false;
        let mut refreshed = false;
        let result = runtime.block_on(change_with_probe(
            &paths,
            e4665_edit(&renamed, add),
            async |_, _, _| {
                called = true;
                Ok(())
            },
            async |_, _| refreshed = true,
        ))?;
        assert!(!called && !refreshed);
        assert_eq!(result.pools[0].keys[0].name, "Personal");
        assert_eq!(result.pools[0].keys[1].name, "Office");
        Ok(())
    }

    fn priority(shown: &pb::VaultPool) -> pb::CheckedVaultOrder {
        let previous_ids: Vec<_> = shown.keys.iter().map(|key| key.key_id.clone()).collect();
        let mut key_ids = previous_ids.clone();
        key_ids.swap(0, 1);
        pb::CheckedVaultOrder {
            expected: Some(shown.clone()),
            order: Some(pb::VaultKeyOrder { previous_ids, key_ids }),
        }
    }

    #[tokio::test]
    async fn e4236_legacy_speech_labels_stay_private_through_verification_and_ordering() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let first = new_id();
        let second = new_id();
        let owner = stored(&id, voice_providers::LEGACY_AZURE_KEY, &format!("area1:{first}"));
        let backup = stored(&new_id(), &first, &format!("area1:{second}"));
        let mut group = Pool::new(id.clone(), String::new());
        group.primary_name = second.clone();
        group.order.push(backup.key_id.clone());
        group.backups.push(backup);
        write(
            &paths,
            &VaultFile {
                keys: vec![owner, stored(&new_id(), &first, &new_id())],
                pools: vec![group],
            },
        )?;
        let before = std::fs::read(paths.vault_file())?;
        let provider = new_id();
        azure(&paths, RESOURCE, &provider)?;
        let shown = listed(&paths)?;
        let checked = verify_saved(&paths, shown.pools[0].clone(), PRIMARY.into(), async |_, _, key| {
            assert!(key == provider);
            Ok(())
        })
        .await?;
        assert!(checked == shown);
        assert!(std::fs::read(paths.vault_file())? == before);
        let speech = &checked.pools[1];
        assert_eq!(speech.name, voice_providers::LEGACY_AZURE_KEY);
        assert_eq!(speech.keys[0].masked, masked_text(&format!("area1:{first}")));
        assert_eq!(speech.keys[1].masked, masked_text(&format!("area1:{second}")));
        for row in &speech.keys {
            assert!(row.name.starts_with("Private key "));
        }
        assert!(checked.keys[3].name == speech.keys[1].name && checked.pools[2].name == checked.keys[3].name);
        assert_ne!(speech.keys[0].name, speech.keys[1].name);
        let moved = change(&paths, request(&id, "", Action::CheckedOrder(priority(speech))), true)?;
        let mut expected = speech.clone();
        expected.keys.reverse();
        assert!(moved.pools[1] == expected);
        let debug = format!("{checked:?} {moved:?}");
        assert!(!debug.contains(&first) && !debug.contains(&second));
        Ok(())
    }

    #[test]
    fn e4203_names_and_values_are_checked_together_and_against_previous_entries() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let set = |id: &str, name: &str, value: &str| pb::SetVaultKey {
            key_id: id.into(),
            name: name.into(),
            value: value.into(),
        };
        let old = new_id();
        let alias = new_id();
        let backup = new_id();
        let owner = set_key(&paths, &set("", "Service", &old))?.0.keys.remove(2);
        let id = &owner.key_id;
        let edit = |save| change(&paths, request(id, "", Action::Save(save)), true);
        let shown = edit(set("", &alias, &backup))?;
        let other = &shown.pools[0].keys[1].key_id;
        let before = std::fs::read(paths.vault_file())?;
        let next = new_id();
        let padded = format!("  {next}  ");
        for invalid in [
            set("", &padded, &next),
            set("", " MÉLANGE ", "mélange"),
            set("", &backup, &next),
            set("", "Other", &alias),
            set(id, &old, &next),
            set(id, "", &alias),
            set(id, "New", "Service"),
        ] {
            let Err(cause) = set_key(&paths, &invalid) else {
                return Err("accepted unsafe owner fields".into());
            };
            assert_eq!(cause.message, invalid_entry().message);
        }
        for invalid in [
            set("", &padded, &next),
            set("", &old, &next),
            set("", "Other", "Service"),
            set(PRIMARY, &backup, ""),
            set(other, &backup, ""),
            set(other, &old, &next),
            set(other, "Renamed", &alias),
            set(other, &padded, &next),
        ] {
            let Err(cause) = edit(invalid) else {
                return Err("accepted unsafe pool fields".into());
            };
            assert_eq!(cause.message, invalid_entry().message);
        }
        assert!(std::fs::read(paths.vault_file())? == before);
        let after = edit(set(other, "Renamed", &next))?;
        assert_eq!(after.pools[0].keys[1].name, "Renamed");
        Ok(())
    }

    #[test]
    fn e4203_legacy_conflicts_keep_masks_and_accept_a_checked_correction() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let old = new_id();
        let mut group = pool(&id, "");
        group.primary_name = "Private key 1".into();
        group.backups[0].name = old.clone();
        let leaked = group.backups[1].value.expose().to_owned();
        write(
            &paths,
            &VaultFile {
                keys: vec![stored(&id, &leaked, &old)],
                pools: vec![group],
            },
        )?;
        let before = std::fs::read(paths.vault_file())?;
        let shown = listed(&paths)?;
        assert!(std::fs::read(paths.vault_file())? == before);
        assert_eq!(shown.keys[2].masked, masked_text(&old));
        let selected = &shown.pools[0];
        assert_eq!(selected.name, shown.keys[2].name);
        let row = &selected.keys[1];
        assert_ne!(row.name, selected.keys[2].name);
        for key in shown.keys.iter().chain(&selected.keys) {
            for label in [&key.name, &key.r#use] {
                assert!(!label.contains(&old) && !label.contains(&leaked));
            }
        }
        let action = Action::Checked(pb::CheckedVaultEdit {
            previous_name: row.name.clone(),
            previous_set_ms: row.set_ms,
            action: Some(Edit::Save(pb::SetVaultKey {
                key_id: row.key_id.clone(),
                name: "Corrected".into(),
                ..Default::default()
            })),
        });
        let corrected = change(&paths, request(&id, "", action), true)?;
        assert_eq!(corrected.pools[0].keys[1].name, "Corrected");
        assert_eq!(corrected.pools[0].keys[1].masked, row.masked);
        assert_eq!(corrected, listed(&paths)?);
        Ok(())
    }

    #[test]
    fn e4203_add_probes_without_the_lock_and_commits_only_to_the_same_list() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for edit in ["replace", "reorder", "rename", "rotate", "remove", "unchanged"] {
            let folder = tempfile::tempdir()?;
            let paths = Paths::new(folder.path());
            installed(&paths)?;
            azure(&paths, RESOURCE, &format!("same{}mask", new_id()))?;
            let before = listed(&paths)?.pools.remove(0);
            let incoming = new_id();
            let add = request(
                AZURE,
                RESOURCE,
                Action::Save(pb::SetVaultKey {
                    key_id: String::new(),
                    name: "Third".into(),
                    value: incoming.clone(),
                }),
            );
            let during = paths.clone();
            let mut probed = false;
            let mut refreshed = false;
            let reply = runtime.block_on(change_with_probe(
                &paths,
                add,
                async |provider, endpoint, value| {
                    assert!(provider == AZURE && endpoint == RESOURCE && value == incoming);
                    probed = true;
                    blocking("concurrent change", move || {
                        let _guard = lock();
                        let mut vault = read(&during)?;
                        let group = &mut vault.pools[0];
                        match edit {
                            "replace" => {
                                let new = format!("same{}mask", new_id());
                                let settings =
                                    serde_json::json!({"azure": {"endpoint": RESOURCE, "key": new, "region": "test", "set_ms": 1}});
                                return voice::write_state_file(&during, &during.voice_providers_file(), settings.to_string().as_bytes());
                            }
                            "reorder" => group.order.reverse(),
                            "rename" => group.backups[0].name = "Edited".into(),
                            "rotate" => group.backups[0].value = Secret::new(new_id()),
                            "remove" => group.remove_backup(&group.backups[0].key_id.clone())?,
                            _ => return Ok(()),
                        }
                        write(&during, &vault)
                    })
                    .await
                },
                async |_, _| {
                    refreshed = true;
                },
            ));
            assert!(probed);
            assert_eq!(refreshed, edit == "unchanged");
            if edit == "unchanged" {
                let after = reply?;
                assert_eq!(after.pools[0].keys[..before.keys.len()], before.keys);
                assert_eq!(after.pools[0].keys[before.keys.len()].name, "Third");
            } else {
                assert!(reply.is_err());
                assert!(!read(&paths)?.pools[0].backups.iter().any(|key| key.value.expose() == incoming));
            }
        }
        Ok(())
    }

    #[test]
    fn e4649_replacements_require_the_same_original_and_raw_ordered_backups() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for checked in [false, true] {
            for edit in [
                "order",
                "original",
                "endpoint",
                "peer",
                "target",
                "refused",
                "unrelated",
                "unchanged",
            ] {
                let folder = tempfile::tempdir()?;
                let paths = Paths::new(folder.path());
                installed(&paths)?;
                let original = format!("same{}mask", new_id());
                azure(&paths, RESOURCE, &original)?;
                let shown = listed(&paths)?.pools.remove(0);
                let target = &shown.keys[0];
                let incoming = new_id();
                let save = pb::SetVaultKey {
                    key_id: target.key_id.clone(),
                    name: target.name.clone(),
                    value: incoming.clone(),
                };
                let action = if checked {
                    Action::Checked(pb::CheckedVaultEdit {
                        previous_name: target.name.clone(),
                        previous_set_ms: target.set_ms,
                        action: Some(Edit::Save(save)),
                    })
                } else {
                    Action::Save(save)
                };
                let mut next = read(&paths)?;
                match edit {
                    "order" => next.pools[0].order.swap(0, 1),
                    "peer" | "target" => {
                        let row = if edit == "peer" { &shown.keys[1] } else { target };
                        let key = next.pools[0]
                            .backups
                            .iter_mut()
                            .find(|k| k.key_id == row.key_id)
                            .ok_or("missing backup")?;
                        let mut value = key.value.expose().to_owned();
                        value.insert_str(value.len() / 2, &new_id());
                        key.value = Secret::new(value);
                    }
                    "unrelated" => {
                        next.pools.push(pool(AZURE, "https://other.example.com"));
                        next.pools.push(pool(OPENROUTER_ID, ""));
                    }
                    _ => {}
                }
                let expected = next.pools.clone();
                let during = paths.clone();
                let mut probed = false;
                let mut refreshed = false;
                let reply = runtime.block_on(change_with_probe(
                    &paths,
                    request(AZURE, RESOURCE, action),
                    async |provider, endpoint, value| {
                        assert!(provider == AZURE && endpoint == RESOURCE && value == incoming);
                        probed = true;
                        if edit == "refused" {
                            return Err(EngineError::invalid("Azure refused this key for this endpoint."));
                        }
                        blocking("concurrent edit", move || {
                            let _guard = lock();
                            if matches!(edit, "original" | "endpoint") {
                                let (resource, key) = if edit == "endpoint" {
                                    ("https://other.example.com", original)
                                } else {
                                    (RESOURCE, format!("same{}mask", new_id()))
                                };
                                let state = serde_json::json!({"azure": {"endpoint": resource, "key": key, "region": "test", "set_ms": 1}});
                                voice::write_state_file(&during, &during.voice_providers_file(), state.to_string().as_bytes())?;
                            }
                            write(&during, &next)
                        })
                        .await
                    },
                    async |_, _| refreshed = true,
                ));
                assert!(probed);
                let current = read(&paths)?;
                let accepted = matches!(edit, "unchanged" | "unrelated");
                assert_eq!(refreshed, accepted, "{edit}");
                if accepted {
                    assert!(reply? == listed(&paths)?);
                    let saved = selected(&current, AZURE, RESOURCE).ok_or("missing pool")?;
                    assert_eq!(saved.order, expected[0].order);
                    assert!(
                        saved
                            .backups
                            .iter()
                            .any(|key| key.key_id == target.key_id && key.value.expose() == incoming && key.set_ms > target.set_ms)
                    );
                    for other in &expected[1..] {
                        assert!(selected(&current, &other.provider_id, &other.endpoint) == Some(other));
                    }
                } else {
                    let error = match edit {
                        "refused" => EngineError::invalid("Azure refused this key for this endpoint."),
                        "endpoint" => EngineError::not_found("This provider changed. Refresh the Vault and try again."),
                        _ => selection_changed(),
                    };
                    assert!(reply == Err(error), "{edit}");
                    assert!(current.pools == expected, "{edit}");
                    if matches!(edit, "peer" | "target" | "original") {
                        assert!(listed(&paths)?.pools[0] == shown);
                    }
                }
            }
        }
        Ok(())
    }

    #[test]
    fn e4649_malformed_or_ambiguous_sources_never_probe_or_rewrite() -> Result<(), Box<dyn std::error::Error>> {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for damage in ["owner", "duplicate", "incomplete", "unknown", "missing", "broken"] {
            let folder = tempfile::tempdir()?;
            let paths = Paths::new(folder.path());
            let shown = installed(&paths)?;
            let mut vault = read(&paths)?;
            let mut save = pb::SetVaultKey {
                key_id: shown.keys[0].key_id.clone(),
                name: shown.keys[0].name.clone(),
                value: new_id(),
            };
            match damage {
                "owner" => vault.keys.push(stored(AZURE, "Collision", &new_id())),
                "duplicate" => vault.pools.push(pool(AZURE, RESOURCE)),
                "incomplete" => vault.pools[0].order.truncate(1),
                "unknown" => vault.pools[0].order[1] = new_id(),
                "missing" => save.key_id = new_id(),
                _ => {}
            }
            if damage == "broken" {
                std::fs::write(paths.vault_file(), b"[")?;
            } else {
                write(&paths, &vault)?;
            }
            let before = std::fs::read(paths.vault_file())?;
            let mut probed = false;
            let mut refreshed = false;
            let reply = runtime.block_on(change_with_probe(
                &paths,
                request(AZURE, RESOURCE, Action::Save(save)),
                async |_, _, _| {
                    probed = true;
                    Ok(())
                },
                async |_, _| refreshed = true,
            ));
            assert!(reply.is_err() && !probed && !refreshed, "{damage}");
            assert!(std::fs::read(paths.vault_file())? == before);
        }
        Ok(())
    }

    async fn observe_discovery(paths: &Paths, update: pb::ChangeVaultPool, expected: Option<&str>) -> Result<pb::Vault, EngineError> {
        let mut discovered = None;
        let reply = change_keys(paths, update, async |target, endpoint| {
            assert_eq!(target.voice_providers_file(), paths.voice_providers_file());
            discovered = Some(endpoint);
        })
        .await;
        assert_eq!(discovered.as_deref(), expected);
        reply
    }

    #[tokio::test]
    async fn e4106_only_real_checked_and_legacy_moves_refresh_azure() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let checked = request(AZURE, RESOURCE, Action::CheckedOrder(priority(&shown)));
        let moved = observe_discovery(&paths, checked.clone(), Some(RESOURCE)).await?;
        assert_ne!(moved.pools[0].keys[0].key_id, shown.keys[0].key_id);
        assert!(observe_discovery(&paths, checked, None).await.is_err());
        let mut same = priority(&moved.pools[0]);
        let order = same.order.as_mut().ok_or("missing order")?;
        order.key_ids.clone_from(&order.previous_ids);
        let legacy = request(AZURE, RESOURCE, Action::Order(order.clone()));
        observe_discovery(&paths, request(AZURE, RESOURCE, Action::CheckedOrder(same)), None).await?;
        observe_discovery(&paths, legacy, None).await?;
        let back = priority(&moved.pools[0]).order.ok_or("missing order")?;
        let restored = observe_discovery(&paths, request(AZURE, RESOURCE, Action::Order(back)), Some(RESOURCE)).await?;
        assert_eq!(restored.pools[0], shown);
        Ok(())
    }

    #[tokio::test]
    async fn e4106_active_removals_refresh_azure_but_renames_do_not() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let key = &shown.keys[0];
        let remove = request(
            AZURE,
            RESOURCE,
            Action::Checked(pb::CheckedVaultEdit {
                previous_name: key.name.clone(),
                previous_set_ms: key.set_ms,
                action: Some(Edit::RemoveId(key.key_id.clone())),
            }),
        );
        let rename = Action::Save(pb::SetVaultKey {
            key_id: shown.keys[1].key_id.clone(),
            name: "Other".into(),
            value: String::new(),
        });
        observe_discovery(&paths, request(AZURE, RESOURCE, rename), None).await?;
        let result = observe_discovery(&paths, remove.clone(), Some(RESOURCE)).await?;
        assert_eq!(result.pools[0].keys.len(), 2);
        assert!(observe_discovery(&paths, remove, None).await.is_err());
        let last = request(AZURE, RESOURCE, Action::RemoveId(shown.keys[1].key_id.clone()));
        let result = observe_discovery(&paths, last, Some(RESOURCE)).await?;
        assert_eq!(result.pools[0].keys[0].key_id, PRIMARY);
        Ok(())
    }

    #[tokio::test]
    async fn e4106_no_discovery_for_inactive_resources_or_other_services() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        azure(&paths, "https://other.example.com", &new_id())?;
        let switched = request(AZURE, RESOURCE, Action::CheckedOrder(priority(&shown)));
        assert!(observe_discovery(&paths, switched, None).await.is_err());
        let inactive = Action::RemoveInactiveId(shown.keys[1].key_id.clone());
        observe_discovery(&paths, request(AZURE, RESOURCE, inactive), None).await?;
        let router = pool(OPENROUTER_ID, "");
        let mut vault = read(&paths)?;
        vault.pools.push(router.clone());
        write(&paths, &vault)?;
        let file = serde_json::json!({"openrouter":{"key":new_id(),"set_ms":1}});
        voice::write_state_file(&paths, &paths.voice_providers_file(), &serde_json::to_vec(&file)?)?;
        let stale = request(AZURE, RESOURCE, Action::CheckedOrder(priority(&shown)));
        assert!(observe_discovery(&paths, stale, None).await.is_err());
        let remove = Action::RemoveInactiveId(shown.keys[0].key_id.clone());
        observe_discovery(&paths, request(AZURE, RESOURCE, remove), None).await?;
        let active = listed(&paths)?.pools.remove(0);
        let reorder = request(OPENROUTER_ID, "", Action::CheckedOrder(priority(&active)));
        observe_discovery(&paths, reorder, None).await?;
        let remove = Action::RemoveId(router.backups[0].key_id.clone());
        observe_discovery(&paths, request(OPENROUTER_ID, "", remove), None).await?;
        Ok(())
    }

    #[test]
    fn e3841_the_clock_wins_only_when_it_is_newer() -> Result<(), EngineError> {
        assert_eq!(key_set_ms(20, None)?, 20);
        assert_eq!(key_set_ms(20, Some(10))?, 20);
        assert_eq!(key_set_ms(20, Some(20))?, 21);
        assert_eq!(key_set_ms(10, Some(20))?, 21);
        assert!(key_set_ms(10, Some(i64::MAX)).is_err());
        Ok(())
    }

    #[test]
    fn e3841_same_mask_invalidates_priority_and_preserves_the_other_provider() -> Result<(), Box<dyn std::error::Error>> {
        use crate::voice_providers::CheckedProvider;

        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let file = paths.voice_providers_file();
        let old = i64::MAX - 1;
        let azure = new_id();
        let router = new_id();
        let deployments = serde_json::json!([{"name":"one","model":"small"}]);
        let initial = serde_json::json!({
            "azure": {"endpoint": RESOURCE, "key": azure, "region": "test", "deployments": deployments, "set_ms": old},
            "openrouter": {"key": router, "set_ms": old},
            "legacy_off": true
        });
        voice::write_state_file(&paths, &file, &serde_json::to_vec(&initial)?)?;
        write(
            &paths,
            &VaultFile {
                keys: vec![],
                pools: vec![pool(AZURE, RESOURCE), pool(OPENROUTER_ID, "")],
            },
        )?;
        let alternatives = std::fs::read(paths.vault_file())?;
        let mut expected = listed(&paths)?;
        for (provider, endpoint, mut value) in [(AZURE, RESOURCE, azure), (OPENROUTER_ID, "", router)] {
            let shown = expected
                .pools
                .iter_mut()
                .find(|row| row.provider_id == provider)
                .ok_or("missing pool")?;
            let pending = request(provider, endpoint, Action::CheckedOrder(priority(shown)));
            let original = shown.keys.iter_mut().find(|key| key.key_id == PRIMARY).ok_or("missing original")?;
            assert_eq!(original.set_ms, old);
            original.set_ms = i64::MAX;
            value.insert_str(value.len() / 2, &new_id());
            let checked = |value: &str| -> Result<_, serde_json::Error> {
                if provider == AZURE {
                    let accepted = serde_json::json!({"endpoint": RESOURCE, "key": value, "region": "test", "set_ms": old});
                    serde_json::from_value(accepted).map(CheckedProvider::Azure)
                } else {
                    Ok(CheckedProvider::OpenRouter(Secret::new(value.to_owned())))
                }
            };
            checked(&value)?.write(&lock(), &paths)?;
            assert!(listed(&paths)? == expected);
            assert!(change(&paths, pending, true).is_err());
            let saved = std::fs::read(&file)?;
            let state: serde_json::Value = serde_json::from_slice(&saved)?;
            assert!(state[provider]["key"] == value);
            assert!(state["azure"]["deployments"] == deployments && state["legacy_off"].as_bool() == Some(true));
            assert!(checked(&new_id())?.write(&lock(), &paths).is_err());
            assert!(std::fs::read(&file)? == saved);
        }
        assert!(std::fs::read(paths.vault_file())? == alternatives);
        Ok(())
    }

    #[test]
    fn e3841_owner_and_backup_replacements_never_saturate_or_rewrite_on_overflow() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let mut owner = stored(&id, "Service", &new_id());
        owner.set_ms = i64::MAX - 1;
        let mut backups = pool(&id, "");
        backups.backups[0].set_ms = i64::MAX;
        let replacement = |key: &StoredKey| pb::SetVaultKey {
            key_id: key.key_id.clone(),
            name: key.name.clone(),
            value: new_id(),
        };
        let first = replacement(&owner);
        let retry = replacement(&owner);
        let backup = request(&id, "", Action::Save(replacement(&backups.backups[0])));
        write(
            &paths,
            &VaultFile {
                keys: vec![owner],
                pools: vec![backups],
            },
        )?;
        let (shown, _) = set_key(&paths, &first)?;
        assert_eq!(
            shown.keys.iter().find(|key| key.key_id == id).ok_or("missing owner")?.set_ms,
            i64::MAX
        );
        let committed = std::fs::read(paths.vault_file())?;
        assert!(set_key(&paths, &retry).is_err());
        assert!(change(&paths, backup, true).is_err());
        assert!(std::fs::read(paths.vault_file())? == committed);
        Ok(())
    }

    #[test]
    fn e3815_priority_reaches_runtime_and_legacy_moves_still_work() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        installed(&paths)?;
        let original = new_id();
        azure(&paths, RESOURCE, &original)?;
        let before = listed(&paths)?;
        assert!(before.checked_order);
        let backup = read(&paths)?.pools[0].backups[0].value.clone();
        let command = request(AZURE, RESOURCE, Action::CheckedOrder(priority(&before.pools[0])));
        let moved = change(&paths, command.clone(), true)?;
        assert!(moved.checked_order);
        let mut expected = before.clone();
        expected.pools[0].keys.swap(0, 1);
        assert_eq!(moved, expected);
        let runtime = ordered_keys(&paths, AZURE, RESOURCE, &original)?;
        assert!(runtime[0] == backup);
        assert!(!format!("{command:?} {moved:?}").contains(backup.expose()));
        assert!(change(&paths, command, true).is_err());
        assert_eq!(listed(&paths)?, moved);
        let legacy = priority(&moved.pools[0]).order.ok_or("missing order")?;
        assert_eq!(change(&paths, request(AZURE, RESOURCE, Action::Order(legacy)), true)?, before);
        Ok(())
    }

    #[test]
    fn e3815_same_id_replacement_or_rename_invalidates_a_pending_move() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let id = new_id();
        let initial = pool(&id, "");
        let mut replacement = initial.backups[0].value.expose().to_owned();
        replacement.insert_str(replacement.len() / 2, &new_id());
        write(
            &paths,
            &VaultFile {
                keys: vec![stored(&id, "Service", &new_id())],
                pools: vec![initial],
            },
        )?;
        for value in [replacement, String::new()] {
            let shown = listed(&paths)?.pools.remove(0);
            let pending = request(&id, "", Action::CheckedOrder(priority(&shown)));
            let key = &shown.keys[1];
            let save = pb::SetVaultKey {
                key_id: key.key_id.clone(),
                name: if value.is_empty() { "Updated".into() } else { key.name.clone() },
                value,
            };
            let changed = change(&paths, request(&id, "", Action::Save(save)), true)?;
            let updated = &changed.pools[0].keys[1];
            assert_eq!(updated.key_id, key.key_id);
            assert_eq!(updated.masked, key.masked);
            assert!(change(&paths, pending, true).is_err());
            assert_eq!(listed(&paths)?, changed);
        }
        let current = listed(&paths)?.pools.remove(0);
        let moved = change(&paths, request(&id, "", Action::CheckedOrder(priority(&current))), true)?;
        assert_eq!(moved.pools[0].keys[0].name, "Updated");
        Ok(())
    }

    #[test]
    fn e3815_requires_complete_matching_snapshot_scope_and_permutation() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let before = std::fs::read(paths.vault_file())?;
        let reject = |provider, endpoint, checked| {
            assert!(change(&paths, request(provider, endpoint, Action::CheckedOrder(checked)), true).is_err());
        };
        let valid = priority(&shown);
        const OTHER: &str = "https://other.example.com";
        reject(OPENROUTER_ID, "", valid.clone());
        reject(AZURE, OTHER, valid.clone());
        let mut missing = valid.clone();
        missing.expected = None;
        reject(AZURE, RESOURCE, missing);
        let mut missing = valid.clone();
        missing.order = None;
        reject(AZURE, RESOURCE, missing);
        for modify in [
            |p: &mut pb::VaultPool| p.provider_id = OPENROUTER_ID.into(),
            |p: &mut pb::VaultPool| p.endpoint = OTHER.into(),
            |p: &mut pb::VaultPool| p.name.clear(),
            |p: &mut pb::VaultPool| p.keys[0].masked.clear(),
            |p: &mut pb::VaultPool| p.keys.reverse(),
            |p: &mut pb::VaultPool| p.keys.clear(),
        ] {
            let mut bad = valid.clone();
            modify(bad.expected.as_mut().ok_or("missing snapshot")?);
            reject(AZURE, RESOURCE, bad);
        }
        for modify in [
            |o: &mut pb::VaultKeyOrder| o.previous_ids.reverse(),
            |o: &mut pb::VaultKeyOrder| o.key_ids.truncate(1),
            |o: &mut pb::VaultKeyOrder| o.key_ids[0] = PRIMARY.into(),
            |o: &mut pb::VaultKeyOrder| o.key_ids[0] = new_id(),
        ] {
            let mut bad = valid.clone();
            modify(bad.order.as_mut().ok_or("missing order")?);
            reject(AZURE, RESOURCE, bad);
        }
        azure(&paths, OTHER, &new_id())?;
        reject(AZURE, RESOURCE, valid);
        reject(AZURE, RESOURCE, priority(&listed(&paths)?.inactive_pools[0]));
        assert!(std::fs::read(paths.vault_file())? == before);
        Ok(())
    }

    #[test]
    fn e3815_ambiguous_or_damaged_pools_do_not_get_rewritten() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let pending = request(AZURE, RESOURCE, Action::CheckedOrder(priority(&shown)));
        let mut vault = read(&paths)?;
        vault.pools.push(pool(AZURE, RESOURCE));
        write(&paths, &vault)?;
        assert!(change(&paths, pending.clone(), true).is_err());
        vault.pools.pop();
        vault.pools[0].order.remove(0);
        write(&paths, &vault)?;
        let partial = listed(&paths)?.pools.remove(0);
        assert!(change(&paths, request(AZURE, RESOURCE, Action::CheckedOrder(priority(&partial))), true).is_err());
        std::fs::write(paths.vault_file(), b"[")?;
        assert!(change(&paths, pending, true).is_err());
        assert!(std::fs::read(paths.vault_file())? == b"[");
        Ok(())
    }

    #[test]
    fn e4552_only_an_exact_billing_refusal_reports_payment_required() {
        for provider in ["Azure", "OpenRouter", "ElevenLabs"] {
            let cause = format!("{provider} answered HTTP 402.");
            assert_eq!(
                check_error(EngineError::invalid(&cause)),
                EngineError::invalid("The provider requires payment for this key.")
            );
            for message in [format!("{cause} {}", new_id()), format!(" {cause}"), cause.to_lowercase()] {
                assert_eq!(
                    check_error(EngineError::invalid(message)),
                    EngineError::invalid("The provider could not confirm access.")
                );
            }
        }
        assert_eq!(
            check_error(EngineError::invalid("Other answered HTTP 402.")),
            EngineError::invalid("The provider could not confirm access.")
        );
    }

    #[test]
    fn e4552_one_probe_and_a_changed_order_supersedes_a_payment_refusal() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let backup = shown
            .keys
            .iter()
            .find(|entry| entry.key_id != PRIMARY)
            .ok_or("missing alternative")?;
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let mut calls = 0;
        for reorder in [false, true] {
            let destination = paths.clone();
            let order = priority(&shown);
            let result = runtime.block_on(verify_saved(&paths, shown.clone(), backup.key_id.clone(), async |_, _, _| {
                calls += 1;
                if reorder {
                    blocking("edit key order", move || {
                        change(&destination, request(AZURE, RESOURCE, Action::CheckedOrder(order)), true)
                    })
                    .await?;
                }
                Err(EngineError::invalid("Azure answered HTTP 402."))
            }));
            if reorder {
                assert_eq!(result, Err(selection_changed()));
            } else {
                assert_eq!(result, Err(EngineError::invalid("The provider requires payment for this key.")));
                assert_eq!(listed(&paths)?.pools, std::slice::from_ref(&shown));
            }
        }
        assert_eq!(calls, 2);
        Ok(())
    }

    #[test]
    fn e3775_checks_only_the_selected_backup_and_never_mutates_or_falls_back() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let before = std::fs::read(paths.vault_file())?;
        let before_providers = std::fs::read(paths.voice_providers_file())?;
        let source = parsed(&paths)?.ok_or("missing pool")?;
        let backup = &source.pools[0].backups[0];
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let mut calls = 0;
        let reply = runtime.block_on(verify_saved(
            &paths,
            shown.clone(),
            backup.key_id.clone(),
            async |provider, endpoint, value| {
                calls += 1;
                assert_eq!(provider, AZURE);
                assert_eq!(endpoint, RESOURCE);
                assert!(value == backup.value.expose());
                Ok(())
            },
        ))?;
        assert_eq!(calls, 1);
        assert_eq!(reply.pools, std::slice::from_ref(&shown));
        assert!(!format!("{reply:?}").contains(backup.value.expose()));
        let failed = runtime
            .block_on(verify_saved(&paths, shown, backup.key_id.clone(), async |_, _, value| {
                calls += 1;
                Err(EngineError::invalid(format!(
                    "Azure could not be reached at this endpoint ({value})."
                )))
            }))
            .err()
            .ok_or("failure expected")?;
        assert_eq!(calls, 2);
        assert_eq!(failed.message, "Could not reach the provider.");
        assert!(!format!("{failed:?}").contains(backup.value.expose()));
        assert!(std::fs::read(paths.vault_file())? == before);
        assert!(std::fs::read(paths.voice_providers_file())? == before_providers);
        Ok(())
    }

    #[test]
    fn e3775_rejects_stale_inactive_or_unsupported_checks_before_contact() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        let mut calls = 0;
        let mut reject = |pool, id: &str| {
            assert!(
                runtime
                    .block_on(verify_saved(&paths, pool, id.to_owned(), async |_, _, _| {
                        calls += 1;
                        Ok(())
                    }))
                    .is_err()
            );
        };
        reject(shown.clone(), &new_id());
        let mut changed = shown.clone();
        changed.keys.swap(0, 1);
        reject(changed, PRIMARY);
        let mut changed = shown.clone();
        changed.keys[0].set_ms += 1;
        reject(changed, PRIMARY);
        reject(
            pb::VaultPool {
                provider_id: new_id(),
                endpoint: String::new(),
                ..shown.clone()
            },
            PRIMARY,
        );
        reject(
            pb::VaultPool {
                endpoint: "https://other.example.com".into(),
                ..shown.clone()
            },
            PRIMARY,
        );
        std::fs::remove_file(paths.voice_providers_file())?;
        reject(shown.clone(), &shown.keys[0].key_id);
        reject(listed(&paths)?.inactive_pools.remove(0), &shown.keys[0].key_id);
        assert_eq!(calls, 0);
        Ok(())
    }

    #[test]
    fn e3775_rechecks_even_a_same_mask_replacement_after_success_or_refusal() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for refuse in [false, true] {
            let destination = paths.clone();
            let id = shown.keys[0].key_id.clone();
            let result = runtime.block_on(verify_saved(&paths, shown.clone(), id.clone(), async move |_, _, _| {
                blocking("concurrent edit", move || {
                    let _one = lock();
                    let mut vault = parsed(&destination)?.ok_or_else(selection_changed)?;
                    let key = vault.pools[0]
                        .backups
                        .iter_mut()
                        .find(|k| k.key_id == id)
                        .ok_or_else(selection_changed)?;
                    let mut value = key.value.expose().to_owned();
                    value.insert_str(value.len() / 2, &new_id());
                    key.value = Secret::new(value);
                    write(&destination, &vault)
                })
                .await?;
                if refuse {
                    Err(EngineError::invalid("Azure refused this key for this endpoint."))
                } else {
                    Ok(())
                }
            }));
            assert_eq!(result, Err(selection_changed()));
            assert_eq!(listed(&paths)?.pools[0], shown);
        }
        Ok(())
    }

    #[test]
    fn e3775_checks_a_standalone_original_and_reports_only_known_causes() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let original = new_id();
        azure(&paths, RESOURCE, &original)?;
        let shown = listed(&paths)?.pools.remove(0);
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
        for (cause, safe) in [
            ("Azure refused this key for this endpoint.", "The provider refused this key."),
            ("Azure answered HTTP 429.", "The provider rate-limited the check."),
            (original.as_str(), "The provider could not confirm access."),
        ] {
            let result = runtime.block_on(verify_saved(&paths, shown.clone(), PRIMARY.into(), async |_, _, value| {
                assert!(value == original);
                Err(EngineError::invalid(cause))
            }));
            assert_eq!(result, Err(EngineError::invalid(safe)));
            assert!(!paths.vault_file().try_exists()?);
        }
        Ok(())
    }

    #[test]
    fn e3775_rejects_duplicate_and_broken_files_without_repairing_them() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let shown = installed(&paths)?;
        let _one = lock();
        let mut vault = parsed(&paths)?.ok_or("missing pool")?;
        assert!(saved_key(&paths, &shown, PRIMARY).is_ok());
        vault.pools.push(pool(AZURE, RESOURCE));
        write(&paths, &vault)?;
        assert!(saved_key(&paths, &shown, PRIMARY).is_err());
        vault.pools.pop();
        let backup = stored(&shown.keys[0].key_id, "Duplicate", &new_id());
        vault.pools[0].backups.push(backup);
        write(&paths, &vault)?;
        assert!(saved_key(&paths, &shown, PRIMARY).is_err());
        std::fs::write(paths.vault_file(), b"[")?;
        assert!(saved_key(&paths, &shown, PRIMARY).is_err());
        assert_eq!(std::fs::read(paths.vault_file())?, b"[");
        Ok(())
    }

    #[test]
    fn e3223_the_exact_dormant_set_is_reenabled_in_its_existing_order() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = Paths::new(dir.path());
        let dormant = pool(ELEVENLABS, "");
        let backups: Vec<_> = dormant.entries(None).map(|(_, _, key)| key.value.expose().to_owned()).collect();
        write(
            &paths,
            &VaultFile {
                pools: vec![dormant],
                ..Default::default()
            },
        )?;
        let original = new_id();
        let agent = new_id();
        let mut setup = pb::ConfigureElevenLabs {
            settings: Some(pb::SetVoiceKey {
                api_key: original.clone(),
                agent_id: agent.clone(),
            }),
            inactive: None,
        };
        assert!(configure(&paths, setup.clone()).is_err());
        let shown = listed(&paths)?.inactive_pools.remove(0);
        let mut stale = shown.clone();
        stale.keys.reverse();
        setup.inactive = Some(stale);
        assert!(configure(&paths, setup.clone()).is_err());
        setup.inactive = Some(shown);
        for (key, id) in [("", agent.as_str()), (&original, ""), (&original, "bad id"), (&backups[0], &agent)] {
            let mut bad = setup.clone();
            bad.settings = Some(pb::SetVoiceKey {
                api_key: key.to_owned(),
                agent_id: id.to_owned(),
            });
            assert!(configure(&paths, bad).is_err());
        }
        assert!(!paths.voice_file().try_exists()?);
        let saved = configure(&paths, setup.clone())?;
        assert!(saved.inactive_pools.is_empty());
        assert_eq!(saved.pools[0].keys[2].key_id, PRIMARY);
        let keys = ordered_keys(&paths, ELEVENLABS, "", &original)?;
        assert!(keys[0].expose() == backups[0] && keys[1].expose() == backups[1] && keys[2].expose() == original);
        assert!(!format!("{saved:?}").contains(&original) && !format!("{saved:?}").contains(&agent));
        assert!(configure(&paths, setup).is_err());
        Ok(())
    }

    #[test]
    fn e3223_invalid_existing_files_never_authorize_an_overwrite() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = Paths::new(dir.path());
        let setup = pb::ConfigureElevenLabs {
            settings: Some(pb::SetVoiceKey {
                api_key: new_id(),
                agent_id: new_id(),
            }),
            inactive: None,
        };
        voice::write_state_file(&paths, &paths.voice_file(), b"{")?;
        assert!(configure(&paths, setup.clone()).is_err());
        assert!(std::fs::read(paths.voice_file())? == b"{");
        std::fs::remove_file(paths.voice_file())?;
        voice::write_state_file(&paths, &paths.vault_file(), b"{")?;
        assert!(configure(&paths, setup).is_err());
        assert!(std::fs::read(paths.vault_file())? == b"{" && !paths.voice_file().try_exists()?);
        Ok(())
    }

    #[test]
    fn e3189_cli_must_not_reactivate_dormant_voice_credentials() -> Result<(), Box<dyn std::error::Error>> {
        use bastion_net::devices::CLI_DEVICE_ID;
        use bastion_term::registry::Caller;

        let dir = tempfile::tempdir()?;
        let paths = Paths::new(dir.path());
        let mut caller = Caller {
            device_id: CLI_DEVICE_ID.into(),
            local: true,
            connection: 1,
            peer_pid: None,
        };
        let request_key = || pb::SetVoiceKey {
            agent_id: new_id(),
            api_key: new_id(),
        };
        voice::set_voice_key(&paths, &caller, &request_key())?;
        write(
            &paths,
            &VaultFile {
                pools: vec![pool(OPENROUTER_ID, ""), pool(ELEVENLABS, "")],
                ..Default::default()
            },
        )?;
        let (off, _) = remove_key(&paths, ELEVENLABS)?;
        let saved = std::fs::read(paths.vault_file())?;
        let refused = voice::set_voice_key(&paths, &caller, &request_key());
        assert!(matches!(refused, Err(e) if e.code == ErrorCode::FailedPrecondition));
        assert!(!paths.voice_file().try_exists()?);
        assert!(std::fs::read(paths.vault_file())? == saved);

        caller.device_id = new_id();
        voice::set_voice_key(&paths, &caller, &request_key())?;
        remove_key(&paths, ELEVENLABS)?;
        for list in off.inactive_pools.iter().filter(|list| list.provider_id == ELEVENLABS) {
            for key in &list.keys {
                change(&paths, request(ELEVENLABS, "", Action::RemoveInactiveId(key.key_id.clone())), true)?;
            }
        }
        caller.device_id = CLI_DEVICE_ID.into();
        voice::set_voice_key(&paths, &caller, &request_key())?;
        remove_key(&paths, ELEVENLABS)?;
        assert_eq!(read(&paths)?.pools.len(), 1);
        std::fs::remove_file(paths.vault_file())?;
        std::fs::create_dir(paths.vault_file())?;
        assert!(voice::set_voice_key(&paths, &caller, &request_key()).is_err());
        assert!(!paths.voice_file().try_exists()?);
        Ok(())
    }

    #[test]
    fn e3190_custom_removal_checks_every_key_and_the_current_order() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = Paths::new(dir.path());
        let provider = new_id();
        let other = new_id();
        let mut vault = VaultFile {
            keys: vec![stored(&provider, "Weather", &new_id()), stored(&other, "Other", &new_id())],
            pools: vec![pool(&provider, "")],
        };
        write(&paths, &vault)?;
        let current = super::super::listed(&paths)?.pools.remove(0);
        let before = std::fs::read(paths.vault_file())?;
        assert!(matches!(remove_key(&paths, &provider), Err(e) if e.code == ErrorCode::FailedPrecondition));
        let remove = |list| change(&paths, request(&provider, "", Action::RemoveCustom(list)), true);
        let mut stale = current.clone();
        stale.keys.pop();
        assert!(remove(stale).is_err());
        let mut stale = current.clone();
        stale.keys.reverse();
        assert!(remove(stale).is_err());
        let mut stale = current.clone();
        stale.keys[0].set_ms += 1;
        assert!(remove(stale).is_err());
        let mut stale = current.clone();
        stale.keys[0].name = "New name".into();
        assert!(remove(stale).is_err());
        assert!(change(&paths, request(&other, "", Action::RemoveCustom(current.clone())), true).is_err());
        assert!(change(&paths, request(X, "", Action::RemoveCustom(current.clone())), true).is_err());
        assert!(std::fs::read(paths.vault_file())? == before);

        // A corrupt saved order must never make hidden keys eligible for deletion.
        let order = vault.pools[0].order.clone();
        vault.pools[0].order.remove(0);
        write(&paths, &vault)?;
        let partial = super::super::listed(&paths)?.pools.remove(0);
        assert!(remove(partial).is_err());
        vault.pools[0].order = order;
        vault.keys[0].set_ms += 1;
        write(&paths, &vault)?;
        assert!(remove(current).is_err());
        let refreshed = super::super::listed(&paths)?.pools.remove(0);
        let after = remove(refreshed.clone())?;
        assert!(remove(refreshed).is_err());
        assert_eq!(after.pools.len(), 1);
        assert_eq!(after.pools[0].provider_id, other);
        assert!(read(&paths)?.pools.is_empty());
        remove_key(&paths, &other)?;
        Ok(())
    }

    #[test]
    fn e3167_an_open_edit_cannot_rename_replace_or_delete_a_newer_credential() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let endpoint = "https://first.example.com";
        let mut initial = pool(AZURE, endpoint);
        // Model simultaneous writes even if the second Mac's clock went backwards.
        let original = &mut initial.backups[0];
        original.set_ms = i64::MAX - 1;
        let old_ms = original.set_ms;
        let id = original.key_id.clone();
        let name = original.name.clone();
        let order = initial.order.clone();
        write(
            &paths,
            &VaultFile {
                keys: vec![],
                pools: vec![initial],
            },
        )?;
        azure(&paths, endpoint, &new_id())?;
        let update = |action, previous_set_ms| {
            request(
                AZURE,
                endpoint,
                Action::Checked(pb::CheckedVaultEdit {
                    previous_name: name.clone(),
                    previous_set_ms,
                    action: Some(action),
                }),
            )
        };
        let save = |value: String| {
            Edit::Save(pb::SetVaultKey {
                key_id: id.clone(),
                name: name.clone(),
                value,
            })
        };
        let replace = update(save(new_id()), old_ms);
        change(&paths, replace.clone(), false)?;
        let changed = change(&paths, replace.clone(), true)?;
        assert!(changed.pools[0].checked_edits);
        assert_eq!(changed.pools[0].keys.iter().map(|k| k.key_id.clone()).collect::<Vec<_>>(), order);
        assert!(change(&paths, replace, true).is_err());
        assert!(change(&paths, update(save(String::new()), old_ms), true).is_err());
        assert!(change(&paths, update(Edit::RemoveId(id.clone()), old_ms), true).is_err());
        let state = read(&paths)?;
        let new_ms = state.pools[0].backups[0].set_ms;
        assert!(new_ms > old_ms);
        azure(&paths, "https://other.example.com", &new_id())?;
        assert!(change(&paths, update(Edit::RemoveInactiveId(id.clone()), old_ms), true).is_err());
        assert!(change(&paths, update(Edit::RemoveId(id.clone()), new_ms), true).is_err());
        let removed = change(&paths, update(Edit::RemoveInactiveId(id), new_ms), true)?;
        assert_eq!(removed.inactive_pools[0].keys.len(), 1);
        Ok(())
    }

    #[test]
    fn e3152_azure_endpoint_and_active_state_must_still_match_when_removing() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let first = "https://first.example.com";
        let second = "https://second.example.com";
        let key = new_id();
        let a = pool(AZURE, first);
        let b = pool(AZURE, second);
        let backup = a.backups[1].key_id.clone();
        let value = a.backups[1].value.expose().to_owned();
        let first_value = b.backups[1].value.expose().to_owned();
        write(
            &paths,
            &VaultFile {
                keys: vec![],
                pools: vec![a, b],
            },
        )?;
        azure(&paths, second, &key)?;
        let before = super::super::listed(&paths)?;
        assert_eq!(before.pools.len(), 1);
        assert_eq!(before.pools[0].endpoint, second);
        assert_eq!(before.inactive_pools.len(), 1);
        let list = &before.inactive_pools[0];
        assert_eq!(list.endpoint, first);
        assert_eq!(list.name, "Microsoft Azure");
        assert_eq!(list.keys.iter().map(|k| k.name.as_str()).collect::<Vec<_>>(), ["Second", "First"]);
        assert_eq!(list.keys[0].masked, masked_text(&value));
        assert!(!format!("{before:?}").contains(&value));
        let removal = Action::RemoveInactiveId(backup.clone());
        let inactive = request(AZURE, first, removal.clone());
        for invalid in [
            request(AZURE, first, Action::RemoveId(backup.clone())),
            request(AZURE, first, Action::Save(pb::SetVaultKey::default())),
            request(AZURE, first, Action::Order(pb::VaultKeyOrder::default())),
            request(AZURE, first, Action::RemoveInactiveId(PRIMARY.into())),
            request(AZURE, second, removal.clone()),
            request(OPENROUTER_ID, first, removal),
            request(AZURE, first, Action::RemoveInactiveId(before.pools[0].keys[0].key_id.clone())),
        ] {
            assert!(change(&paths, invalid, true).is_err());
        }
        azure(&paths, first, &key)?;
        assert!(change(&paths, inactive.clone(), true).is_err());
        assert!(ordered_keys(&paths, AZURE, first, &key)?[0].expose() == value);
        azure(&paths, second, &key)?;
        let after = change(&paths, inactive, true)?;
        assert_eq!(after.pools, before.pools);
        assert_eq!(after.inactive_pools[0].keys, list.keys[1..]);
        let runtime = ordered_keys(&paths, AZURE, second, &key)?;
        assert!(runtime[0].expose() == first_value && runtime[2].expose() == key);
        Ok(())
    }

    #[test]
    fn e3152_disabled_provider_keeps_capacity_until_its_last_backup_is_removed() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let dormant = pool(ELEVENLABS, "");
        let keys = (dormant.backups.len()..VAULT_KEYS_MAX)
            .map(|n| stored(&new_id(), &format!("Account {n}"), &new_id()))
            .collect();
        write(
            &paths,
            &VaultFile {
                keys,
                pools: vec![dormant],
            },
        )?;
        let voice = serde_json::json!({"api_key": new_id(), "agent_id": new_id()});
        voice::write_state_file(&paths, &paths.voice_file(), &serde_json::to_vec(&voice)?)?;
        let snapshot = super::super::listed(&paths)?;
        let active = &snapshot.pools[0];
        assert_eq!(active.provider_id, ELEVENLABS);
        assert!(snapshot.inactive_pools.is_empty());
        let (off, _) = remove_key(&paths, ELEVENLABS)?;
        assert_eq!(off.inactive_pools[0].keys, active.keys[..2]);
        let add = pb::SetVaultKey {
            name: "One more".into(),
            value: new_id(),
            key_id: String::new(),
        };
        assert!(matches!(set_key(&paths, &add), Err(e) if e.code == ErrorCode::LimitExceeded));
        for backup in &off.inactive_pools[0].keys {
            let remove = request(ELEVENLABS, "", Action::RemoveInactiveId(backup.key_id.clone()));
            change(&paths, remove, true)?;
        }
        let saved = read(&paths)?;
        assert!(saved.pools.is_empty());
        assert_eq!(saved.keys.len(), VAULT_KEYS_MAX - 2);
        let (after, _) = set_key(&paths, &add)?;
        assert!(after.keys.starts_with(&off.keys));
        Ok(())
    }

    #[test]
    fn e3152_unsafe_or_unreadable_provider_data_never_proves_inactivity() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let marker = new_id();
        let endpoint = format!("https://owner:{marker}@one.example.com");
        let router = pool(OPENROUTER_ID, "");
        let blocked = request(OPENROUTER_ID, "", Action::RemoveInactiveId(router.order[0].clone()));
        let unsafe_pool = pool(AZURE, &endpoint);
        let invalid = request(AZURE, &endpoint, Action::RemoveInactiveId(unsafe_pool.order[0].clone()));
        let owner = new_id();
        let vault = VaultFile {
            keys: vec![stored(&owner, "My account", &new_id())],
            pools: vec![unsafe_pool, router, pool(ELEVENLABS, "")],
        };
        write(&paths, &vault)?;
        azure(&paths, &endpoint, &new_id())?;
        let reply = super::super::listed(&paths)?;
        assert!(!format!("{reply:?}").contains(&marker));
        assert!(reply.pools.iter().all(|p| p.provider_id != AZURE));
        assert!(change(&paths, invalid.clone(), true).is_err());
        std::fs::remove_file(paths.voice_providers_file())?;
        assert!(change(&paths, invalid, true).is_err());
        assert!(!format!("{:?}", super::super::listed(&paths)?).contains(&marker));
        for file in [paths.voice_file(), paths.voice_providers_file()] {
            voice::write_state_file(&paths, &file, b"{")?;
        }
        for unreadable in [false, true] {
            if unreadable {
                for file in [paths.voice_file(), paths.voice_providers_file()] {
                    std::fs::remove_file(&file)?;
                    std::fs::create_dir(file)?;
                }
            }
            let reply = super::super::listed(&paths)?;
            assert_eq!(reply.pools.len(), 1);
            assert_eq!(reply.pools[0].provider_id, owner);
            assert!(reply.inactive_pools.is_empty());
            assert!(change(&paths, blocked.clone(), true).is_err());
        }
        assert_eq!(stored_count(&read(&paths)?), stored_count(&vault));
        Ok(())
    }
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

    #[test]
    fn e3120_a_legacy_snapshot_expires_when_azure_changes() -> Result<(), Box<dyn std::error::Error>> {
        let folder = tempfile::tempdir()?;
        let paths = Paths::new(folder.path());
        let marker = new_id();
        let owner = stored(&new_id(), voice_providers::LEGACY_AZURE_KEY, &format!("region:{marker}"));
        write(
            &paths,
            &VaultFile {
                keys: vec![owner],
                pools: vec![],
            },
        )?;
        let legacy = || legacy_speech_keys(&paths, "region", &marker);
        assert_eq!(legacy()?.len(), 1);
        let file = paths.voice_providers_file();
        let unsafe_endpoint = "https://resource.example.com?test";
        for state in [
            serde_json::json!({"legacy_off": true}),
            serde_json::json!({"azure": {"endpoint": "https://resource.example.com", "key": marker, "region": "region", "set_ms": 1}}),
            serde_json::json!({"azure": {"endpoint": unsafe_endpoint, "key": marker, "region": "region", "set_ms": 1}}),
        ] {
            voice::write_state_file(&paths, &file, &serde_json::to_vec(&state)?)?;
            assert!(legacy().is_err());
            assert!(ordered_keys(&paths, AZURE, unsafe_endpoint, &marker).is_err());
        }
        Ok(())
    }
}
