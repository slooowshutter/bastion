//! E4509. The choice for a new Claude chat is independent of switching at a limit.

use std::collections::{HashMap, HashSet};

use bastion_core::EngineError;
use bastion_protocol::{
    ids::{is_valid_id, new_id},
    pb::{AgentAccount, ClaudeNewChatMode, Organization, PreferClaudeAccount, ReadClaudeNewChatMode, SetClaudeNewChatMode},
};
use bastion_store::{LimitSampleRow, Result as StoreResult, Store, StoreError, usage_query::standard_window};

use super::{AGENT, accounts};
use crate::engine::{Engine, now_ms};

const ORDERED: &str = "ordered";
const MOST_ROOM: &str = "most-room";

fn key(id: &str, created_ms: u64) -> String {
    format!("claude_new_chat_mode:{id}:{created_ms}")
}

fn saved(store: &Store, key: &str) -> StoreResult<(String, String)> {
    let Some(value) = store.engine_value(key)? else {
        return Ok((ORDERED.into(), String::new()));
    };
    match value.split_once(':') {
        Some((mode @ (ORDERED | MOST_ROOM), revision)) if is_valid_id(revision) => Ok((mode.into(), revision.into())),
        _ => Err(StoreError::Corrupt("invalid saved Claude account choice".into())),
    }
}

fn encoded(mode: &str) -> String {
    format!("{mode}:{}", new_id())
}

fn claude_slots(accounts: &[AgentAccount]) -> StoreResult<Vec<usize>> {
    let mut ids = HashSet::new();
    let mut names = HashSet::new();
    let mut slots = Vec::new();
    for (index, account) in accounts.iter().enumerate() {
        if !is_valid_id(&account.account_id) || !ids.insert(&account.account_id) {
            return Err(StoreError::Refused("the organization has invalid account IDs".into()));
        }
        if account.agent == AGENT {
            let name = account.name.trim().to_lowercase();
            if name.is_empty() || !names.insert(name) {
                return Err(StoreError::Refused("Claude accounts need distinct names".into()));
            }
            slots.push(index);
        }
    }
    Ok(slots)
}

fn reviewed(store: &Store, id: &str, name: &str, accounts: &[AgentAccount]) -> StoreResult<Organization> {
    if !is_valid_id(id) {
        return Err(StoreError::Invalid("choose a valid organization".into()));
    }
    let org = store
        .organization(id)?
        .ok_or_else(|| StoreError::NotFound("the organization is gone".into()))?;
    if org.name != name || org.accounts != accounts {
        return Err(StoreError::Refused("the account list changed, review it again".into()));
    }
    Ok(org)
}

/// An explicit preference overrides Automatic even if the chosen account is already first.
pub(crate) fn prefer(store: &Store, request: PreferClaudeAccount) -> StoreResult<Organization> {
    if !is_valid_id(&request.account_id) {
        return Err(StoreError::Invalid("choose a valid account".into()));
    }
    let mut org = reviewed(
        store,
        &request.organization_id,
        &request.organization_name,
        &request.expected_accounts,
    )?;
    let slots = claude_slots(&org.accounts)?;
    let place = slots
        .iter()
        .position(|&i| org.accounts[i].account_id == request.account_id)
        .ok_or_else(|| StoreError::Invalid("choose a Claude account in this organization".into()))?;
    for pair in slots[..=place].windows(2).rev() {
        org.accounts.swap(pair[0], pair[1]);
    }
    let key = key(&org.organization_id, org.created_ms);
    let reset = (saved(store, &key)?.0 == MOST_ROOM).then(|| encoded(ORDERED));
    if place != 0 {
        store.update_organization_and_mode(&org, reset.as_deref().map(|value| (key.as_str(), value)))?;
    } else if let Some(value) = reset {
        store.set_engine_value(&key, &value)?;
    }
    Ok(org)
}

fn read(store: &Store, target: ReadClaudeNewChatMode) -> StoreResult<ClaudeNewChatMode> {
    if target.created_ms == 0 || i64::try_from(target.created_ms).is_err() || target.organization_name.trim().is_empty() {
        return Err(StoreError::Invalid("choose a valid organization".into()));
    }
    let org = reviewed(store, &target.organization_id, &target.organization_name, &target.expected_accounts)?;
    if org.created_ms != target.created_ms || claude_slots(&org.accounts)?.is_empty() {
        return Err(StoreError::Refused("review the organization and its Claude accounts again".into()));
    }
    let (mode, revision) = saved(store, &key(&org.organization_id, org.created_ms))?;
    Ok(ClaudeNewChatMode {
        target: Some(target),
        mode,
        revision,
    })
}

fn set(store: &Store, request: SetClaudeNewChatMode) -> StoreResult<()> {
    let Some(target) = request.target else {
        return Err(StoreError::Invalid("choose an organization".into()));
    };
    if !matches!(request.mode.as_str(), ORDERED | MOST_ROOM)
        || (!request.expected_revision.is_empty() && !is_valid_id(&request.expected_revision))
    {
        return Err(StoreError::Invalid("choose a valid Claude account mode and revision".into()));
    }
    let key = key(&target.organization_id, target.created_ms);
    if read(store, target)?.revision != request.expected_revision {
        return Err(StoreError::Refused("the Claude account choice changed, review it again".into()));
    }
    store.set_engine_value(&key, &encoded(&request.mode))
}

fn most_room(accounts: &[String], samples: Vec<LimitSampleRow>, now: u64) -> Option<String> {
    let mut grouped = HashMap::<String, Vec<LimitSampleRow>>::new();
    for sample in samples {
        if sample.agent == AGENT {
            grouped.entry(sample.account.clone()).or_default().push(sample);
        }
    }
    let mut fallback = None;
    let mut best = None;
    for account in accounts {
        let fresh = accounts::kind_samples(grouped.remove(account).unwrap_or_default(), AGENT, account, now);
        if !accounts::qualifies(&fresh) {
            continue;
        }
        fallback.get_or_insert(account);
        // Equally recent readings can disagree across the probe and the event stream.
        let used = fresh
            .iter()
            .filter(|row| row.ts_ms <= now && row.resets_at_ms.is_none_or(|reset| reset == 0 || reset > now))
            .filter(|row| standard_window(&row.window) == "session")
            .filter_map(|row| row.used_percent)
            .filter(|value| value.is_finite() && *value >= 0.0)
            .reduce(f64::max);
        if let Some(used) = used
            && best.is_none_or(|(_, previous)| used < previous)
        {
            best = Some((account, used));
        }
    }
    best.map(|(account, _)| account).or(fallback).or(accounts.first()).cloned()
}

impl Engine {
    pub(crate) fn read_claude_new_chat_mode(&self, target: ReadClaudeNewChatMode) -> Result<ClaudeNewChatMode, EngineError> {
        self.store(|store| read(store, target))
    }

    pub(crate) fn set_claude_new_chat_mode(&self, request: SetClaudeNewChatMode) -> Result<(), EngineError> {
        self.store(|store| set(store, request))
    }

    pub(super) fn most_room_account(&self, project_id: &str) -> Result<Option<String>, EngineError> {
        self.store(|store| {
            let project = store
                .project(project_id)?
                .ok_or_else(|| StoreError::NotFound("the project is gone".into()))?;
            if project.chief {
                return Ok(None);
            }
            let Some(org) = store.organization(&project.organization_id)? else {
                return Ok(None);
            };
            if saved(store, &key(&org.organization_id, org.created_ms))?.0 == ORDERED || claude_slots(&org.accounts)?.is_empty() {
                return Ok(None);
            }
            Ok(most_room(
                &accounts::kind_accounts(&org, AGENT),
                store.latest_limits_with_ties()?,
                now_ms(),
            ))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_core::limits::LIMIT_SAMPLE_FRESH;
    use bastion_store::UsageRows;

    const NOW: u64 = 10_000_000;

    fn session(name: &str, used: f64) -> LimitSampleRow {
        LimitSampleRow {
            ts_ms: NOW,
            account: name.into(),
            agent: AGENT.into(),
            window: "five_hour".into(),
            used_percent: Some(used),
            resets_at_ms: None,
            status: "allowed".into(),
            source: "event".into(),
            trigger: "event".into(),
            chat_id: None,
            turn_id: None,
        }
    }

    fn winner(samples: Vec<LimitSampleRow>) -> Option<String> {
        most_room(&["first".into(), "second".into()], samples, NOW)
    }

    #[test]
    fn e4509_a_known_session_beats_an_unknown_one_and_order_breaks_ties() {
        assert_eq!(winner(vec![]).as_deref(), Some("first"));
        let first = session("first", 4.0);
        let second = session("second", 4.0);
        assert_eq!(winner(vec![second.clone(), first.clone()]).as_deref(), Some("first"));
        for row in [
            LimitSampleRow {
                used_percent: None,
                ..first.clone()
            },
            session("first", f64::NAN),
            session("first", f64::NEG_INFINITY),
            session("first", -1.0),
            LimitSampleRow {
                ts_ms: NOW - LIMIT_SAMPLE_FRESH.as_millis() as u64,
                ..first.clone()
            },
            LimitSampleRow {
                ts_ms: NOW + 1,
                ..first.clone()
            },
            LimitSampleRow {
                resets_at_ms: Some(NOW),
                ..first.clone()
            },
            LimitSampleRow {
                window: "seven_day".into(),
                ..first.clone()
            },
            LimitSampleRow {
                agent: "codex".into(),
                ..first
            },
        ] {
            assert_eq!(winner(vec![row, second.clone()]).as_deref(), Some("second"));
        }
    }

    #[test]
    fn e4509_a_full_week_still_blocks_until_reset_and_all_full_keeps_order() {
        let week = LimitSampleRow {
            ts_ms: NOW - LIMIT_SAMPLE_FRESH.as_millis() as u64,
            window: "seven_day".into(),
            resets_at_ms: Some(NOW + 1),
            ..session("first", 100.0)
        };
        let first = session("first", 0.0);
        assert_eq!(winner(vec![first.clone(), week.clone()]).as_deref(), Some("second"));
        assert_eq!(winner(vec![week.clone(), session("second", 100.0)]).as_deref(), Some("first"));
        let reset = LimitSampleRow {
            resets_at_ms: Some(NOW),
            ..week
        };
        assert_eq!(winner(vec![reset, first, session("second", 10.0)]).as_deref(), Some("first"));
    }

    #[test]
    fn e4509_event_and_probe_at_one_time_use_the_higher_of_both_readings() -> StoreResult<()> {
        let store = Store::open_in_memory(NOW)?;
        let old = LimitSampleRow {
            ts_ms: NOW - 1,
            ..session("first", 99.0)
        };
        let probe = LimitSampleRow {
            source: "probe".into(),
            ..session("first", 30.0)
        };
        store.insert_usage(&UsageRows {
            limits: vec![old, session("first", 1.0), probe, session("second", 15.0)],
            ..Default::default()
        })?;
        let mut latest = store.latest_limits_with_ties()?;
        assert_eq!(latest.len(), 3);
        assert_eq!(winner(latest.clone()).as_deref(), Some("second"));
        latest.reverse();
        assert_eq!(winner(latest).as_deref(), Some("second"));
        assert_eq!(store.latest_limits()?.len(), 2);
        Ok(())
    }

    #[test]
    fn e4509_corrupt_data_is_rejected_and_a_different_creation_starts_ordered() -> StoreResult<()> {
        let store = Store::open_in_memory(NOW)?;
        let id = new_id();
        let old = key(&id, NOW);
        for value in [encoded("unknown"), "ordered:".into(), "most-room:invalid".into(), String::new()] {
            store.set_engine_value(&old, &value)?;
            assert!(matches!(saved(&store, &old), Err(StoreError::Corrupt(_))));
        }
        store.set_engine_value(&old, &encoded(MOST_ROOM))?;
        assert_eq!(saved(&store, &old)?.0, MOST_ROOM);
        assert_eq!(saved(&store, &key(&id, NOW + 1))?, (ORDERED.into(), String::new()));
        Ok(())
    }
}
