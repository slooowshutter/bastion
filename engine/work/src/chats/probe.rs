//! P3.6 (lead): when a limit probe runs, and its rows (CONTRACTS-3.md
//! sections 17.3 and 17.4).

use std::collections::HashMap;
use std::path::Path;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use pitwall_agent::claude::probe::{self, ProbeSpec};
use pitwall_agent::claude::usage_text::{ProbeWindow, parse_usage};
use pitwall_core::limits::{PROBE_BACKOFF_FIRST, PROBE_BACKOFF_MAX, PROBE_MIN_INTERVAL, PROBE_WAIT};
use pitwall_store::{LimitSampleRow, UsageRows};

use super::{claude_program, config_dir};
use crate::engine::{Engine, now_ms};

/// The probes of each account.
#[derive(Default)]
pub(crate) struct Probes {
    accounts: Mutex<HashMap<String, AccountProbe>>,
}

#[derive(Default)]
struct AccountProbe {
    running: bool,
    last_start: Option<Instant>,
    /// Set after a probe with no window: the wait before the next one.
    backoff: Option<Duration>,
}

impl AccountProbe {
    /// Rule 2 and 3 of 17.3: a probe may start now.
    fn may_start(&self, now: Instant) -> bool {
        let gap = self.backoff.unwrap_or(PROBE_MIN_INTERVAL);
        !self.running && self.last_start.is_none_or(|last| now.duration_since(last) >= gap)
    }

    /// The end of a probe. Returns true when the account changed between
    /// "works" and "fails": that change is logged.
    fn ended(&mut self, gave_windows: bool) -> bool {
        self.running = false;
        let was_failing = self.backoff.is_some();
        self.backoff = match (gave_windows, self.backoff) {
            (true, _) => None,
            (false, None) => Some(PROBE_BACKOFF_FIRST),
            (false, Some(wait)) => Some((wait * 2).min(PROBE_BACKOFF_MAX)),
        };
        was_failing == gave_windows
    }
}

impl Engine {
    /// Asks for a probe of the limits of `account` (section 17.3). It runs
    /// beside the caller, which never waits for it.
    pub(crate) fn probe_limits(&self, account: &str, trigger: &'static str, chat_id: &str, turn_id: &str) {
        // A planned stop of the engine starts no probe: nothing would stop it.
        if self.chats_stopping() {
            return;
        }
        {
            let Ok(mut accounts) = self.chats().probes.accounts.lock() else {
                tracing::error!("the lock of the limit probes is poisoned");
                return;
            };
            let entry = accounts.entry(account.to_string()).or_default();
            let now = Instant::now();
            if !entry.may_start(now) {
                return;
            }
            entry.running = true;
            entry.last_start = Some(now);
        }
        let engine = self.clone();
        let (account, chat_id, turn_id) = (account.to_string(), chat_id.to_string(), turn_id.to_string());
        tokio::spawn(async move {
            let (ts_ms, windows, cause) = engine.run_probe(&account).await;
            let changed = match engine.chats().probes.accounts.lock() {
                Ok(mut accounts) => accounts.entry(account.clone()).or_default().ended(!windows.is_empty()),
                Err(_) => false,
            };
            if changed && windows.is_empty() {
                tracing::warn!(account, cause, "the limit probe gives no window: the next ones wait longer");
            } else if changed {
                tracing::info!(account, "the limit probe gives windows again");
            }
            if windows.is_empty() {
                return;
            }
            let rows = UsageRows {
                limits: windows
                    .into_iter()
                    .map(|window| sample_row(ts_ms, &account, trigger, &chat_id, &turn_id, window))
                    .collect(),
                ..UsageRows::default()
            };
            if let Err(error) = engine.store(|s| s.insert_usage(&rows)) {
                tracing::error!(%error, account, "the samples of a limit probe could not be stored");
            }
        });
    }

    /// One probe: its start time, the windows that it gave, and why it gave
    /// none (empty when it gave some).
    async fn run_probe(&self, account: &str) -> (u64, Vec<ProbeWindow>, String) {
        let ts_ms = now_ms();
        let folder = self.paths().state().join("probe");
        let spec = match claude_program(self.paths()) {
            Ok(program) => ProbeSpec {
                program: vec![program],
                folder: folder.clone(),
                config_dir: config_dir(&self.inner.options.home, account),
            },
            Err(error) => return (ts_ms, Vec::new(), error.message),
        };
        if let Err(error) = tokio::fs::create_dir_all(&folder).await {
            return (ts_ms, Vec::new(), format!("the folder of the probe could not be made: {error}"));
        }
        let text = match probe::run(&spec, PROBE_WAIT).await {
            Ok(text) => text,
            Err(error) => return (ts_ms, Vec::new(), error.to_string()),
        };
        // The zone file is read from disk: off the runtime.
        let windows = tokio::task::spawn_blocking(move || {
            // A name that starts with `/` would replace the folder in `join`.
            parse_usage(&text, ts_ms, &|zone| {
                (!zone.starts_with('/')).then(|| std::fs::read(Path::new("/usr/share/zoneinfo").join(zone)).ok())?
            })
        })
        .await
        .unwrap_or_else(|error| {
            tracing::error!(%error, "the text of a limit probe could not be read");
            Vec::new()
        });
        let cause = if windows.is_empty() {
            "the answer of /usage holds no window".to_string()
        } else {
            String::new()
        };
        (ts_ms, windows, cause)
    }
}

fn sample_row(ts_ms: u64, account: &str, trigger: &str, chat_id: &str, turn_id: &str, window: ProbeWindow) -> LimitSampleRow {
    LimitSampleRow {
        ts_ms,
        account: account.to_string(),
        agent: "claude".to_string(),
        window: window.name,
        used_percent: Some(window.used_percent),
        resets_at_ms: window.resets_at_ms,
        status: window.status.to_string(),
        source: "probe".to_string(),
        trigger: trigger.to_string(),
        chat_id: (!chat_id.is_empty()).then(|| chat_id.to_string()),
        turn_id: (!turn_id.is_empty()).then(|| turn_id.to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lead_probe_waits_30_seconds_then_backs_off_and_comes_back() {
        let mut probe = AccountProbe::default();
        let start = Instant::now();
        assert!(probe.may_start(start));
        probe.running = true;
        probe.last_start = Some(start);
        assert!(!probe.may_start(start + PROBE_MIN_INTERVAL * 2), "one at a time");
        assert!(!probe.ended(true), "works, as before");
        assert!(!probe.may_start(start + PROBE_MIN_INTERVAL / 2));
        assert!(probe.may_start(start + PROBE_MIN_INTERVAL));
        // No window: 5 minutes, then 10, ... at most 1 hour.
        assert!(probe.ended(false), "a change to failing is logged");
        assert_eq!(probe.backoff, Some(PROBE_BACKOFF_FIRST));
        assert!(!probe.may_start(start + PROBE_MIN_INTERVAL));
        assert!(probe.may_start(start + PROBE_BACKOFF_FIRST));
        assert!(!probe.ended(false));
        assert_eq!(probe.backoff, Some(PROBE_BACKOFF_FIRST * 2));
        for _ in 0..10 {
            probe.ended(false);
        }
        assert_eq!(probe.backoff, Some(PROBE_BACKOFF_MAX));
        assert!(probe.ended(true), "a change back is logged");
        assert_eq!(probe.backoff, None);
    }
}
