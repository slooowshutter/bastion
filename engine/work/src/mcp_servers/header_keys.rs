//! The whole list occupies the original protected slot. Legacy clients cannot
//! forward an envelope as a header because the prefix is not an HTTP value.

use super::{Engine, EngineError, ErrorCode, McpServerRow, SERVER_CHANGED, Secret, pb};
use crate::vault::matches_value;
use bastion_core::limits::{SECRET_MAX_BYTES, VAULT_KEYS_MAX, VAULT_NAME_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use pb::mcp_header_keys::Action;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

const PREFIX: &str = "\0bastion:header:1:";
const PRIMARY: &str = "primary";

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    server_id: String,
    created_ms: u64,
    url: String,
    header_name: String,
    keys: Vec<Entry>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Entry {
    key_id: String,
    name: String,
    value: String,
}

fn stale() -> EngineError {
    EngineError::new(ErrorCode::FailedPrecondition, SERVER_CHANGED)
}

fn invalid() -> EngineError {
    EngineError::invalid("Check the header keys. Use distinct names and valid header values.")
}

pub(super) fn enrolled(value: &Secret) -> bool {
    value.expose().contains('\0')
}

fn valid_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= VAULT_NAME_MAX_BYTES
        && name.trim() == name
        && !name.chars().any(|c| {
            c.is_control() || matches!(c, '\u{061c}' | '\u{200e}' | '\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
        })
}

fn credential<'a>(header: &str, value: &'a str) -> Option<(&'a str, &'a str)> {
    let (scheme, rest) = value.split_once(' ')?;
    // Authorization accepts extension schemes. Keep arbitrary text in custom
    // headers opaque unless it starts with a known authentication scheme.
    let auth = header.eq_ignore_ascii_case("Authorization") || header.eq_ignore_ascii_case("Proxy-Authorization");
    let known = ["Bearer", "Basic", "Token", "ApiKey", "Api-Key", "Key"];
    let recognized = if auth {
        !scheme.is_empty() && scheme.chars().all(super::is_token_char)
    } else {
        known.iter().any(|s| s.eq_ignore_ascii_case(scheme))
    };
    recognized.then(|| (scheme, rest.trim_start_matches(' ')))
}

fn validate(keys: &[Entry]) -> Result<(), EngineError> {
    if keys.len() > VAULT_KEYS_MAX {
        return Err(EngineError::new(
            ErrorCode::LimitExceeded,
            "Remove a header key before adding another.",
        ));
    }
    let mut ids = HashSet::new();
    let mut names = HashSet::new();
    let mut values = HashSet::new();
    for key in keys {
        let value = &key.value;
        if !(key.key_id == PRIMARY || is_valid_id(&key.key_id))
            || !ids.insert(&key.key_id)
            || !valid_name(&key.name)
            || !names.insert(key.name.to_ascii_lowercase())
            || value.is_empty()
            || value.len() > SECRET_MAX_BYTES
            || value.trim() != value
            || value.chars().any(char::is_control)
            || !values.insert(value)
        {
            return Err(invalid());
        }
    }
    if keys.iter().any(|entry| values.contains(&entry.name)) {
        return Err(invalid());
    }
    Ok(())
}

impl Envelope {
    fn new(row: &McpServerRow) -> Self {
        Self {
            server_id: row.server_id.clone(),
            created_ms: row.created_ms,
            url: row.url.clone(),
            header_name: row.header_name.clone(),
            keys: Vec::new(),
        }
    }

    fn load(row: &McpServerRow, value: Option<Secret>) -> Result<Self, EngineError> {
        let mut list = Self::new(row);
        let Some(value) = value else { return Ok(list) };
        if enrolled(&value) {
            let raw = value.expose().strip_prefix(PREFIX).ok_or_else(invalid)?;
            let saved: Self = serde_json::from_str(raw).map_err(|_| invalid())?;
            if saved.server_id != row.server_id
                || saved.created_ms != row.created_ms
                || saved.url != row.url
                || saved.header_name != row.header_name
                || saved.keys.is_empty()
            {
                return Err(stale());
            }
            list = saved;
        } else {
            list.keys.push(Entry {
                key_id: PRIMARY.into(),
                name: "Original".into(),
                value: value.expose().to_owned(),
            });
        }
        validate(&list.keys)?;
        Ok(list)
    }

    fn stored(&self) -> Result<Option<Secret>, EngineError> {
        if self.keys.is_empty() {
            return Ok(None);
        }
        let encoded = serde_json::to_string(self).map_err(|_| invalid())?;
        Ok(Some(Secret::new(format!("{PREFIX}{encoded}"))))
    }

    // Old lists could embed complete credentials in longer labels.
    // Derive stable aliases from public IDs without rewriting stored labels.
    fn aliases(&self) -> HashMap<String, String> {
        let mut aliases = HashMap::new();
        let credentials: Vec<_> = self
            .keys
            .iter()
            .map(|key| (&key.value, credential(&self.header_name, &key.value)))
            .collect();
        let private = |name: &str| {
            let part = credential(&self.header_name, name);
            credentials.iter().any(|(value, parsed)| {
                matches_value(name, value)
                    || parsed.is_some_and(|(scheme, secret)| {
                        matches_value(name, secret)
                            || part.is_some_and(|(prefix, rest)| prefix.eq_ignore_ascii_case(scheme) && matches_value(rest, secret))
                    })
            })
        };
        let mut names: HashSet<_> = self.keys.iter().map(|key| key.name.to_ascii_lowercase()).collect();
        for key in self.keys.iter().filter(|key| private(&key.name)) {
            let id = key.key_id.split_once('-').map_or(key.key_id.as_str(), |(part, _)| part);
            let mut label = format!("Private key ({id})");
            let mut next = 1;
            let mut compact = false;
            loop {
                if private(&label) {
                    // A suffix cannot hide a secret in the fixed prefix. Compact
                    // names stay below the masking threshold for a full list,
                    // so each existing name or secret excludes at most one.
                    compact = true;
                } else if names.insert(label.to_ascii_lowercase()) {
                    break;
                }
                next += 1;
                label = if compact {
                    format!("#{id}-{next}")
                } else {
                    format!("Private key ({id}) {next}")
                };
            }
            aliases.insert(key.key_id.clone(), label);
        }
        aliases
    }

    fn reply(&self, target: pb::McpHeaderTarget, revision: String) -> pb::McpHeaderList {
        let mut aliases = self.aliases();
        pb::McpHeaderList {
            target: Some(target),
            revision,
            keys: self
                .keys
                .iter()
                .map(|key| pb::McpHeaderKey {
                    key_id: key.key_id.clone(),
                    name: aliases.remove(&key.key_id).unwrap_or_else(|| key.name.clone()),
                })
                .collect(),
        }
    }

    fn edit(&mut self, action: Action) -> Result<(), EngineError> {
        let mut aliases = self.aliases();
        let find = |id: &str| self.keys.iter().position(|key| key.key_id == id).ok_or_else(stale);
        match action {
            Action::Add(input) if input.key_id.is_empty() => {
                self.keys.push(Entry {
                    key_id: new_id(),
                    name: input.name,
                    value: input.value,
                });
            }
            Action::Replace(input) if input.name.is_empty() => {
                let i = find(&input.key_id)?;
                self.keys[i].value = input.value;
            }
            Action::Rename(input) => {
                let i = find(&input.key_id)?;
                aliases.remove(&input.key_id);
                self.keys[i].name = input.name;
            }
            Action::RemoveId(id) => {
                let i = find(&id)?;
                aliases.remove(&id);
                self.keys.remove(i);
            }
            Action::Order(order) if self.keys.len() == order.key_ids.len() => {
                let mut ordered = Vec::with_capacity(order.key_ids.len());
                for id in order.key_ids {
                    let i = self.keys.iter().position(|key| key.key_id == id).ok_or_else(invalid)?;
                    ordered.push(self.keys.swap_remove(i));
                }
                self.keys = ordered;
            }
            _ => return Err(invalid()),
        }
        validate(&self.keys)?;
        // Never introduce a collision, nor expose a retired credential on an
        // untouched row. Its old label must be renamed or removed first.
        if self.aliases() != aliases {
            return Err(invalid());
        }
        Ok(())
    }
}

pub(super) fn values(row: &McpServerRow, slot: Secret) -> Result<Vec<Secret>, EngineError> {
    let list = Envelope::load(row, Some(slot))?;
    Ok(list.keys.into_iter().map(|key| Secret::new(key.value)).collect())
}

impl Engine {
    pub(crate) async fn mcp_header_keys(&self, request: pb::McpHeaderKeys) -> Result<pb::McpHeaderList, EngineError> {
        let target = request.target.ok_or_else(invalid)?;
        let action = request.action.ok_or_else(invalid)?;
        let trust = self.inner.servers.trust.lock().await;
        let row = self.server_row(&target.server_id)?;
        if row.transport != "http"
            || row.auth != "header"
            || row.created_ms != target.created_ms
            || row.url != target.url
            || row.header_name != target.header_name
        {
            return Err(stale());
        }
        let store = self.secrets().await?;
        let (revision, current) = store.header_snapshot(&row.server_id)?;
        let mut list = Envelope::load(&row, current)?;
        if matches!(action, Action::Read(_)) {
            if !request.expected_revision.is_empty() {
                return Err(invalid());
            }
            return Ok(list.reply(target, revision));
        }
        if request.expected_revision != revision {
            return Err(stale());
        }
        let reconnect = row.enabled && !matches!(action, Action::Rename(_));
        list.edit(action)?;
        let memory = if reconnect { Some(self.tool_memory().await?) } else { None };
        let next = store
            .replace_header(&row.server_id, &revision, list.stored()?)
            .await?
            .ok_or_else(stale)?;
        if let Some(memory) = memory {
            self.launch(&row, memory);
        }
        drop(trust);
        self.publish_server(&row.server_id, true).await?;
        Ok(list.reply(target, next))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn server() -> McpServerRow {
        McpServerRow {
            server_id: new_id(),
            created_ms: 1,
            name: "test".into(),
            transport: "http".into(),
            auth: "header".into(),
            url: "https://example.invalid/tools".into(),
            header_name: "Authorization".into(),
            enabled: false,
            command: vec![],
            env_names: vec![],
            oauth_issuer: String::new(),
            oauth_redirect_uri: String::new(),
        }
    }

    fn add(name: &str, value: &str) -> Action {
        Action::Add(pb::McpHeaderValue {
            name: name.into(),
            value: value.into(),
            ..Default::default()
        })
    }

    #[test]
    fn e4515_full_values_and_scheme_credentials_use_the_scalar_boundary() -> Result<(), EngineError> {
        use bastion_core::limits::VAULT_MASK_MIN_CHARS;

        let marker: String = format!("é{}", new_id()).chars().take(VAULT_MASK_MIN_CHARS).collect();
        let short: String = marker.chars().take(VAULT_MASK_MIN_CHARS - 1).collect();
        let mut row = server();
        for (header, scheme) in [("Authorization", "Custom"), ("X-Api-Key", "Bearer")] {
            row.header_name = header.into();
            for prefix in [String::new(), format!("{scheme}   ")] {
                let long_value = format!("{prefix}{marker}");
                let label = format!("Work ({})", marker.to_uppercase());
                let error = Envelope::new(&row)
                    .edit(add(&label, &long_value))
                    .expect_err("embedded value accepted");
                assert!(error.message == invalid().message);
                let short_value = format!("{prefix}{short}");
                Envelope::new(&row).edit(add(&format!("Work ({short})"), &short_value))?;
                assert!(Envelope::new(&row).edit(add(&short.to_uppercase(), &short_value)).is_err());
            }
            assert!(
                Envelope::new(&row)
                    .edit(add(&format!("{scheme} {short}"), &format!("{scheme}   {short}")))
                    .is_err()
            );
        }
        let opaque = format!("ordinary {marker}");
        Envelope::new(&row).edit(add(&marker, &opaque))?;
        assert!(Envelope::new(&row).edit(add(&format!("{opaque} backup"), &opaque)).is_err());
        Ok(())
    }

    #[test]
    fn e4515_edits_check_every_label_against_every_credential() -> Result<(), EngineError> {
        let row = server();
        let marker = new_id();
        let value = format!("Bearer {marker}");
        let label = format!("Work {}", marker.to_uppercase());
        let mut list = Envelope::new(&row);
        list.edit(add("Work", &value))?;
        assert!(list.edit(add(&label, &new_id())).is_err());

        let mut list = Envelope::new(&row);
        list.edit(add(&label, &new_id()))?;
        assert!(list.edit(add("Work", &value)).is_err());

        let mut list = Envelope::load(&row, Some(Secret::new(new_id())))?;
        list.edit(add(&label, &new_id()))?;
        assert!(
            list.edit(Action::Replace(pb::McpHeaderValue {
                key_id: PRIMARY.into(),
                value: value.clone(),
                ..Default::default()
            }))
            .is_err()
        );

        let mut list = Envelope::load(&row, Some(Secret::new(new_id())))?;
        list.edit(add("Work", &value))?;
        assert!(
            list.edit(Action::Rename(pb::McpHeaderKey {
                key_id: PRIMARY.into(),
                name: label
            }))
            .is_err()
        );
        Ok(())
    }

    #[test]
    fn e4515_legacy_embedded_values_keep_stable_safe_aliases_through_repair() -> Result<(), Box<dyn std::error::Error>> {
        let row = server();
        let id = new_id();
        let prefix = id.split_once('-').ok_or("missing ID segment")?.0;
        // A secret in the old alias itself would survive every numeric suffix.
        let marker = format!("Private key ({prefix})");
        let mut old = Envelope::load(&row, Some(Secret::new(format!("Bearer {marker}"))))?;
        old.keys.push(Entry {
            key_id: id.clone(),
            name: format!("{marker} backup"),
            value: new_id(),
        });
        let slot = old.stored()?.ok_or("empty fixture")?;
        let load = || Envelope::load(&row, Some(slot.clone()));
        let names = |list: &Envelope| list.reply(pb::McpHeaderTarget::default(), new_id()).keys;
        let mut list = load()?;
        let public = names(&list);
        assert!(public == names(&load()?));
        assert!(public.iter().all(|key| valid_name(&key.name) && !matches_value(&key.name, &marker)));
        assert!(public[0].name != public[1].name);
        assert!(list.stored()?.ok_or("empty list")?.expose() == slot.expose());
        assert!(load()?.edit(Action::RemoveId(PRIMARY.into())).is_err());
        assert!(
            load()?
                .edit(Action::Replace(pb::McpHeaderValue {
                    key_id: PRIMARY.into(),
                    value: new_id(),
                    ..Default::default()
                }))
                .is_err()
        );
        list.edit(Action::Rename(pb::McpHeaderKey {
            key_id: id,
            name: "Spare".into(),
        }))?;
        assert!(names(&list)[1].name == "Spare");
        assert!(values(&row, list.stored()?.ok_or("empty list")?)? == values(&row, slot)?);
        list.edit(Action::RemoveId(PRIMARY.into()))?;
        Ok(())
    }

    #[test]
    fn e4241_checks_each_scheme_credential_against_all_names_in_both_orders() -> Result<(), EngineError> {
        let marker = new_id();
        let alias = marker.to_ascii_uppercase();
        let mut row = server();
        for (header, scheme) in [
            ("X-Api-Key", "bEaReR"),
            ("Authorization", "Basic"),
            ("AUTHORIZATION", "Custom-Scheme"),
        ] {
            row.header_name = header.into();
            let value = format!("{scheme}   {marker}");
            let error = Envelope::new(&row)
                .edit(add(&alias, &value))
                .expect_err("accepted a credential as its own label");
            assert_eq!(error.message, invalid().message);
            assert!(!format!("{error:?}").to_ascii_lowercase().contains(&marker));
            assert!(Envelope::new(&row).edit(add(&format!("{scheme} {marker}"), &value)).is_err());
            let mut list = Envelope::new(&row);
            list.edit(add("Work", &value))?;
            assert!(list.edit(add(&alias, &new_id())).is_err());
            let mut list = Envelope::new(&row);
            list.edit(add(&alias, &new_id()))?;
            assert!(list.edit(add("Work", &value)).is_err());
        }
        row.header_name = "X-Api-Key".into();
        for opaque in [format!("ordinary {marker}"), format!("Bearer:{marker}"), format!("part/{marker}")] {
            Envelope::new(&row).edit(add(&marker, &opaque))?;
        }
        Ok(())
    }

    #[test]
    fn e4241_loaded_collisions_can_be_corrected_without_exposing_or_changing_header_values() -> Result<(), Box<dyn std::error::Error>> {
        let row = server();
        let marker = new_id();
        let value = format!("Bearer {marker}");
        let mut old = Envelope::load(&row, Some(Secret::new(value.clone())))?;
        let reply = |list: &Envelope| list.reply(pb::McpHeaderTarget::default(), new_id());
        assert_eq!(reply(&old).keys[0].name, "Original");
        let id = new_id();
        let visible = format!("Private key ({})", id.split_once('-').ok_or("missing ID segment")?.0);
        old.keys[0].name = visible.clone();
        old.keys.push(Entry {
            key_id: id.clone(),
            name: marker.clone(),
            value: new_id(),
        });
        let slot = old.stored()?.ok_or("missing list")?;
        let ordered = values(&row, slot.clone())?;
        assert!(ordered[0].expose() == value && ordered[1].expose() == old.keys[1].value);
        let load = || Envelope::load(&row, Some(slot.clone()));
        let mut loaded = load()?;
        let shown = reply(&loaded);
        assert_eq!(shown.keys[0].name, visible);
        assert!(shown.keys[1].name.starts_with("Private key"));
        assert_ne!(shown.keys[1].name, visible);
        assert_eq!(shown.keys[1].key_id, id);
        assert!(!format!("{shown:?}").contains(&marker));
        assert!(loaded.stored()?.ok_or("missing list")?.expose() == slot.expose());
        assert!(load()?.edit(Action::RemoveId(PRIMARY.into())).is_err());
        assert!(
            load()?
                .edit(Action::Replace(pb::McpHeaderValue {
                    key_id: PRIMARY.into(),
                    value: new_id(),
                    ..Default::default()
                }))
                .is_err()
        );
        assert!(load()?.edit(Action::RemoveId(id.clone())).is_ok());
        loaded.edit(Action::Rename(pb::McpHeaderKey {
            key_id: id,
            name: "Weekend".into(),
        }))?;
        assert_eq!(reply(&loaded).keys[1].name, "Weekend");
        assert!(values(&row, loaded.stored()?.ok_or("missing list")?)? == ordered);
        Ok(())
    }
}
