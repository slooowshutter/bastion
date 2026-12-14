//! The whole list occupies the original protected slot. Legacy clients cannot
//! forward an envelope as a header because the prefix is not an HTTP value.

use super::{Engine, EngineError, ErrorCode, McpServerRow, SERVER_CHANGED, Secret, pb};
use bastion_core::limits::{SECRET_MAX_BYTES, VAULT_KEYS_MAX, VAULT_NAME_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use pb::mcp_header_keys::Action;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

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

    fn reply(&self, target: pb::McpHeaderTarget, revision: String) -> pb::McpHeaderList {
        pb::McpHeaderList {
            target: Some(target),
            revision,
            keys: self
                .keys
                .iter()
                .map(|key| pb::McpHeaderKey {
                    key_id: key.key_id.clone(),
                    name: key.name.clone(),
                })
                .collect(),
        }
    }

    fn edit(&mut self, action: Action) -> Result<(), EngineError> {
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
                self.keys[i].name = input.name;
            }
            Action::RemoveId(id) => {
                let i = find(&id)?;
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
        validate(&self.keys)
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
