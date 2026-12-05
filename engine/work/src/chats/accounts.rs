//! Card E46. The account of a chat (CONTRACTS-6.md section 9): the copy of
//! the transcript of a session from one config folder to another (9.1),
//! and which account comes next at a limit (9.2).
//!
//! Every look at the accounts of an organization and at their limit
//! samples is in this file: `Engine::kind_accounts_of` and
//! `Engine::fresh_limits`.
//!
//! Card E64 (part 5) adds the public functions `kind_accounts`,
//! `kind_samples` and `account_folder`: every lookup of a limit is by the
//! kind and the account together (CONTRACTS-5.md 12.3, 13.1). Card E61
//! uses them in the methods of `Engine` below, for the kind of the chat,
//! and adds the change of account of Codex (13.2: `copy_codex_session`).

use std::collections::{HashMap, HashSet};
use std::io;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::LIMIT_SAMPLE_FRESH;
use bastion_store::usage_query::standard_window;
use bastion_store::{LimitSampleRow, UsageRows};

use bastion_agent::decode::AgentKind;

use super::config_dir;
use crate::engine::{Engine, now_ms};

/// The agent of the samples of the tests below.
#[cfg(test)]
use super::AGENT;

/// The config folder of an account of `claude`, as a folder of the disk:
/// the default folder `<home>/.claude` for the alias `a` (CONTRACTS-3.md 3.2).
pub(crate) fn config_folder(home: &Path, account: &str) -> PathBuf {
    config_dir(home, account).unwrap_or_else(|| home.join(".claude"))
}

/// The name that Claude gives the folder of the transcripts of a working
/// folder: every character that is not an ASCII letter or digit is `-`.
pub(crate) fn encoded_folder(folder: &Path) -> String {
    folder
        .to_string_lossy()
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect()
}

/// A session ID is a part of a path here, and it comes from a frame of the
/// agent: letters, digits, `-` and `_` only.
fn is_session_name(session: &str) -> bool {
    !session.is_empty() && session.len() <= 128 && session.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

/// What `copy_transcript` did.
#[derive(Debug, PartialEq, Eq)]
pub(super) enum Copied {
    /// The transcript is in the config folder of the new account.
    Done,
    /// Both config folders hold the same file (a link of `projects`).
    Same,
    /// The old account has no transcript of this session.
    Missing,
}

/// True when both paths are there and resolve to the same file or folder.
fn same_place(one: &Path, other: &Path) -> bool {
    match (one.canonicalize(), other.canonicalize()) {
        (Ok(one), Ok(other)) => one == other,
        _ => false,
    }
}

/// Removes a file, a link or a folder with what it holds. Nothing there is fine.
fn remove(path: &Path) -> io::Result<()> {
    let removed = match path.symlink_metadata() {
        Ok(meta) if meta.is_dir() => std::fs::remove_dir_all(path),
        Ok(_) => std::fs::remove_file(path),
        Err(error) => Err(error),
    };
    match removed {
        Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

/// Copies a folder with what it holds. A link in it is made again as a
/// link: the copy never reads what a link of the agent points at.
fn copy_folder(from: &Path, to: &Path) -> io::Result<()> {
    std::fs::create_dir(to)?;
    for entry in std::fs::read_dir(from)? {
        let entry = entry?;
        let (source, target) = (entry.path(), to.join(entry.file_name()));
        let kind = entry.file_type()?;
        if kind.is_dir() {
            copy_folder(&source, &target)?;
        } else if kind.is_symlink() {
            std::os::unix::fs::symlink(std::fs::read_link(&source)?, &target)?;
        } else if kind.is_file() {
            std::fs::copy(&source, &target)?;
        }
    }
    Ok(())
}

/// Step 2 of CONTRACTS-6.md 9.1. The file
/// `<from>/projects/<encoded folder>/<session>.jsonl` goes to the same path
/// under `to`, as a new file and a rename over the old one, always: an
/// older copy would miss the newer turns. The folder `<session>/` beside
/// it goes the same way when it is there. Nothing is copied when both
/// paths resolve to the same file. `from` and `to` are config folders,
/// `folder` is the absolute folder of the workspace. The config folder
/// `to` is never made: with none there, the copy fails. Blocking.
pub(super) fn copy_transcript(from: &Path, to: &Path, folder: &Path, session: &str) -> io::Result<Copied> {
    if !is_session_name(session) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "the session ID of the agent is no file name",
        ));
    }
    let encoded = encoded_folder(folder);
    let (source_dir, target_dir) = (from.join("projects").join(&encoded), to.join("projects").join(&encoded));
    let name = format!("{session}.jsonl");
    let (source, target) = (source_dir.join(&name), target_dir.join(&name));
    // The names themselves are never followed: a transcript that the
    // agent made a link is no transcript.
    let is = |path: &Path, wanted: fn(&std::fs::Metadata) -> bool| path.symlink_metadata().is_ok_and(|meta| wanted(&meta));
    if !is(&source, std::fs::Metadata::is_file) {
        return Ok(Copied::Missing);
    }
    if same_place(&source, &target) {
        return Ok(Copied::Same);
    }
    if !to.is_dir() {
        return Err(io::Error::new(io::ErrorKind::NotFound, "the new account has no config folder"));
    }
    std::fs::create_dir_all(&target_dir)?;
    let new_file = target_dir.join(format!(".bastion-copy-{name}"));
    remove(&new_file)?;
    std::fs::copy(&source, &new_file)?;
    std::fs::rename(&new_file, &target)?;

    // The files of the session that the agent keeps beside the transcript.
    let (source, target) = (source_dir.join(session), target_dir.join(session));
    if is(&source, std::fs::Metadata::is_dir) {
        let (new_folder, old_folder) = (
            target_dir.join(format!(".bastion-copy-{session}")),
            target_dir.join(format!(".bastion-old-{session}")),
        );
        remove(&new_folder)?;
        remove(&old_folder)?;
        copy_folder(&source, &new_folder)?;
        // A folder with files is not renamed over: the old one steps aside.
        let had_old = match std::fs::rename(&target, &old_folder) {
            Ok(()) => true,
            Err(error) if error.kind() == io::ErrorKind::NotFound => false,
            Err(error) => return Err(error),
        };
        std::fs::rename(&new_folder, &target)?;
        if had_old {
            remove(&old_folder)?;
        }
    }
    Ok(Copied::Done)
}

/// Of the samples of one account: for each standard window, its newest
/// samples, of any source, when they are newer than `LIMIT_SAMPLE_FRESH`,
/// or when they say that the window is full until a reset still ahead
/// (9.3): a full window counts until its reset, so no chat tries the
/// account again before it. Two samples of one window at the same moment
/// both stay.
pub(super) fn fresh_windows(samples: Vec<LimitSampleRow>, now_ms: u64) -> Vec<LimitSampleRow> {
    let fresh_ms = u64::try_from(LIMIT_SAMPLE_FRESH.as_millis()).unwrap_or(u64::MAX);
    let mut newest: HashMap<String, Vec<LimitSampleRow>> = HashMap::new();
    for sample in samples {
        let window = newest.entry(standard_window(&sample.window)).or_default();
        match window.first().map(|kept| kept.ts_ms.cmp(&sample.ts_ms)) {
            Some(std::cmp::Ordering::Greater) => {}
            Some(std::cmp::Ordering::Equal) => window.push(sample),
            _ => *window = vec![sample],
        }
    }
    // A full window whose reset passed says nothing, however fresh: the
    // window is new (9.4).
    let reset_passed = |sample: &LimitSampleRow| is_full(sample) && sample.resets_at_ms.is_some_and(|at| at != 0 && at <= now_ms);
    let counts = |sample: &LimitSampleRow| {
        !reset_passed(sample)
            && (sample.ts_ms.saturating_add(fresh_ms) > now_ms || (is_full(sample) && sample.resets_at_ms.is_some_and(|at| at > now_ms)))
    };
    newest.into_values().flatten().filter(counts).collect()
}

/// A sample says that its window is used up: a known percent of 100 or
/// more, or the status `rejected` or `limited`.
fn is_full(sample: &LimitSampleRow) -> bool {
    sample.used_percent.is_some_and(|percent| percent >= 100.0) || matches!(sample.status.as_str(), "rejected" | "limited")
}

/// An account can take a chat when no fresh window of it is full (9.2,
/// 9.3). An account with no fresh sample at all qualifies.
pub(super) fn qualifies(fresh: &[LimitSampleRow]) -> bool {
    !fresh.iter().any(is_full)
}

/// The earliest reset of a full window, or 0 when it is not known.
pub(super) fn earliest_reset(fresh: &[LimitSampleRow]) -> u64 {
    fresh
        .iter()
        .filter(|sample| is_full(sample))
        .filter_map(|sample| sample.resets_at_ms.filter(|at| *at != 0))
        .min()
        .unwrap_or(0)
}

/// When an account at its limit has room again (9.4): the latest known
/// reset of its full windows, as every one of them must reset. 0: no full
/// window with a known reset.
pub(super) fn ready_at(fresh: &[LimitSampleRow]) -> u64 {
    fresh
        .iter()
        .filter(|sample| is_full(sample))
        .filter_map(|sample| sample.resets_at_ms.filter(|at| *at != 0))
        .max()
        .unwrap_or(0)
}

/// The next account at a limit (9.2): the accounts in their order, from the
/// one after `current` and then from the first, once around. Never
/// `current`, never one of `tried`, and only one that `qualifies`.
pub(super) fn next_account(
    accounts: &[String],
    current: &str,
    tried: &HashSet<String>,
    qualifies: impl Fn(&str) -> bool,
) -> Option<String> {
    // An account that is not in the list (the alias `a` of an organization
    // that does not name it): the look starts at the first.
    let start = accounts.iter().position(|account| account == current).map_or(0, |index| index + 1);
    (0..accounts.len())
        .map(|step| &accounts[(start + step) % accounts.len()])
        .find(|account| *account != current && !tried.contains(*account) && qualifies(account))
        .cloned()
}

/// The account that a chat on `current` goes back to (9.3): the first one
/// of the order before `current` that is not one of `tried` and that
/// `qualifies`. `None` when there is none, or when `current` is not in
/// the list (the owner's alias `a` of an organization that does not name
/// it): then no account comes before it.
pub(super) fn earlier_account(
    accounts: &[String],
    current: &str,
    tried: &HashSet<String>,
    qualifies: impl Fn(&str) -> bool,
) -> Option<String> {
    let place = accounts.iter().position(|account| account == current)?;
    accounts[..place]
        .iter()
        .find(|account| !tried.contains(*account) && qualifies(account))
        .cloned()
}

/// Card E64. The names of the accounts of `organization` whose `agent` is
/// `kind` (`claude`, `codex` or `acp`: the kind of 13.1, never the ID of an
/// agent entry), in their order. An account of another kind is never in
/// the list, also with the same name.
pub fn kind_accounts(organization: &bastion_protocol::pb::Organization, kind: &str) -> Vec<String> {
    organization
        .accounts
        .iter()
        .filter(|account| account.agent == kind)
        .map(|account| account.name.clone())
        .collect()
}

/// Card E64. The fresh samples of one account of one kind (12.3,
/// CONTRACTS-6.md 9.2 and 9.3): of `samples`, those whose `agent` is `kind` and
/// whose `account` is `account` (both compared exactly), then
/// `fresh_windows` of them at `now_ms`. So a full window of Claude `a`
/// never counts against Codex `a`. The windows of Codex are grouped by
/// `standard_window`, which knows their names (`codex:<slot>:300` and
/// `codex:<slot>:10080`, 12.2).
pub fn kind_samples(samples: Vec<LimitSampleRow>, kind: &str, account: &str, now_ms: u64) -> Vec<LimitSampleRow> {
    let mine: Vec<LimitSampleRow> = samples
        .into_iter()
        .filter(|sample| sample.agent == kind && sample.account == account)
        .collect();
    fresh_windows(mine, now_ms)
}

/// Card E64. The config folder of an account of a kind on the disk (13.1),
/// to know if the account ever logged in on this host (9.2: an account with
/// no folder never takes a chat): `<home>/.claude-<account>` for `claude`,
/// `<home>/.codex-<account>` for `codex`. `None` for the account `a` (its
/// folder is the default, and it can always take a chat), for the kind
/// `acp` (one login, 13.1), for an account `provider:<x>`, and for another
/// kind. An account name with a `/`, or that is `.` or `..`, gives `None`
/// too: it is a part of a path.
pub fn account_folder(home: &Path, kind: &str, account: &str) -> Option<PathBuf> {
    if account == "a" || account.starts_with("provider:") || account.contains('/') || account == "." || account == ".." {
        return None;
    }
    let folder = AgentKind::from_name(kind)?.spec().config_folder;
    (!folder.is_empty()).then(|| home.join(format!("{folder}-{account}")))
}

/// The config folder of an account of `codex` on the disk (13.1): `a` is
/// the default folder `<home>/.codex` (`CODEX_HOME` not set), `<x>` is
/// `<home>/.codex-<x>`. `None` for a name that `account_folder` refuses.
pub(crate) fn codex_folder(home: &Path, account: &str) -> Option<PathBuf> {
    match account {
        "a" => Some(home.join(AgentKind::Codex.spec().config_folder)),
        _ => account_folder(home, AgentKind::Codex.name(), account),
    }
}

/// Step 1 of CONTRACTS-5.md 13.2: 36 characters, hex digits and `-` in the
/// form 8-4-4-4-12.
pub(crate) fn is_uuid(id: &str) -> bool {
    let parts: Vec<&str> = id.split('-').collect();
    id.len() == 36
        && parts.iter().map(|part| part.len()).eq([8, 4, 4, 4, 12])
        && parts.iter().all(|part| part.bytes().all(|byte| byte.is_ascii_hexdigit()))
}

/// The names of the folders of `folder` whose name is digits only, sorted.
/// A link is not followed: it is no folder of the agent.
fn digit_folders(folder: &Path) -> io::Result<Vec<std::ffi::OsString>> {
    let mut names = Vec::new();
    for entry in std::fs::read_dir(folder)? {
        let entry = entry?;
        let name = entry.file_name();
        let digits = name
            .to_str()
            .is_some_and(|text| !text.is_empty() && text.bytes().all(|byte| byte.is_ascii_digit()));
        if digits && entry.file_type()?.is_dir() {
            names.push(name);
        }
    }
    names.sort();
    Ok(names)
}

/// Step 2 of 13.2: the session file of a thread,
/// `sessions/<yyyy>/<mm>/<dd>/rollout-<time>-<id>.jsonl` under the config
/// folder `home` of an account, as a path relative to `home`. The folders
/// under `sessions/` are read (three levels, names of digits only), and the
/// end of each file name is compared with `-<id>.jsonl` as text: the ID is
/// never put into a pattern or a shell line. `None` when there is none (or
/// no `sessions` folder). Only a regular file counts. Blocking.
pub(crate) fn find_codex_session(home: &Path, id: &str) -> io::Result<Option<PathBuf>> {
    let end = format!("-{id}.jsonl");
    let sessions = Path::new("sessions");
    let years = match digit_folders(&home.join(sessions)) {
        Ok(years) => years,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(error),
    };
    for year in years {
        for month in digit_folders(&home.join(sessions).join(&year))? {
            for day in digit_folders(&home.join(sessions).join(&year).join(&month))? {
                let relative = sessions.join(&year).join(&month).join(&day);
                for entry in std::fs::read_dir(home.join(&relative))? {
                    let entry = entry?;
                    let named = entry.file_name().to_str().is_some_and(|name| name.ends_with(&end));
                    if named && entry.file_type()?.is_file() {
                        return Ok(Some(relative.join(entry.file_name())));
                    }
                }
            }
        }
    }
    Ok(None)
}

/// Steps 1 to 3 of 13.2 for the session `id` of a Codex chat, from the
/// config folder `from` to `to`: the file of step 2 is copied to the same
/// relative path under `to`, as a new file and a rename over the old one.
/// `Missing` when `from` has no such file; `Same` when both paths resolve
/// to one file. `to` is never made: with none there, the copy fails. An ID
/// that is no UUID is `InvalidInput`. Blocking.
pub(super) fn copy_codex_session(from: &Path, to: &Path, id: &str) -> io::Result<Copied> {
    if !is_uuid(id) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "the session ID of the agent is no UUID",
        ));
    }
    let Some(relative) = find_codex_session(from, id)? else {
        return Ok(Copied::Missing);
    };
    let (source, target) = (from.join(&relative), to.join(&relative));
    if same_place(&source, &target) {
        return Ok(Copied::Same);
    }
    if !to.is_dir() {
        return Err(io::Error::new(io::ErrorKind::NotFound, "the new account has no config folder"));
    }
    let folder = target.parent().ok_or_else(|| io::Error::other("a session file with no folder"))?;
    std::fs::create_dir_all(folder)?;
    let name = target.file_name().ok_or_else(|| io::Error::other("a session file with no name"))?;
    let new_file = folder.join(format!(".bastion-copy-{}", name.to_string_lossy()));
    remove(&new_file)?;
    std::fs::copy(&source, &new_file)?;
    std::fs::rename(&new_file, &target)?;
    Ok(Copied::Done)
}

impl Engine {
    /// The names of the accounts of the organization of a workspace whose
    /// `agent` is `kind` (13.1), in their order, and whether a chat changes
    /// its account by itself at a limit (`Organization.account_change`:
    /// `automatic`, also when empty).
    pub(super) fn kind_accounts_of(&self, workspace_id: &str, kind: AgentKind) -> Result<(Vec<String>, bool), EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let Some(organization) = self.store(|s| s.organization(&project.organization_id))? else {
            return Ok((Vec::new(), true));
        };
        let automatic = organization.account_change != "manual";
        Ok((kind_accounts(&organization, kind.name()), automatic))
    }

    /// A chat that waits at a limit continues by itself after the reset
    /// (9.4): its own choice when it made one, else
    /// `Organization.continue_at_reset` is not `off`. A store that does not
    /// answer: on.
    pub(super) fn continues_at_reset(&self, workspace_id: &str, st: &super::State) -> bool {
        match st.continue_choice.as_str() {
            "on" => return true,
            "off" => return false,
            _ => {}
        }
        let organization = self
            .workspace(workspace_id)
            .and_then(|workspace| self.project(&workspace.project_id))
            .and_then(|project| self.store(|s| s.organization(&project.organization_id)));
        !matches!(organization, Ok(Some(organization)) if organization.continue_at_reset == "off")
    }

    /// An account of `kind` can take a chat at a limit (9.2): its fresh
    /// samples of that kind `qualify`, and it has a config folder. An
    /// account other than `a` with no config folder never logged in on
    /// this host: the engine never makes that folder to move a chat there.
    pub(super) fn can_take(&self, kind: AgentKind, account: &str) -> bool {
        let folder = account_folder(&self.inner.options.home, kind.name(), account);
        (account == "a" || folder.is_some_and(|folder| folder.is_dir())) && qualifies(&self.fresh_limits(kind, account))
    }

    /// The fresh limit samples of one account of one kind (12.3): of what
    /// the store holds, those of that kind and account (`kind_samples`). A
    /// store that does not answer gives none, with a line in the log: the
    /// account then counts as one with no sample.
    pub(super) fn fresh_limits(&self, kind: AgentKind, account: &str) -> Vec<LimitSampleRow> {
        match self.store(|s| s.latest_limits()) {
            Ok(samples) => kind_samples(samples, kind.name(), account, now_ms()),
            Err(error) => {
                tracing::error!(%error, account, "the limit samples of an account could not be read");
                Vec::new()
            }
        }
    }

    /// Accounts of `kind` across organizations on this host, existing folders
    /// only, with qualifying (not full) accounts first in order, then full ones.
    /// Falls back to `["a"]` when no organization names an existing account.
    pub(crate) fn host_accounts(&self, kind: AgentKind) -> Vec<String> {
        let organizations = match self.store(|s| s.organizations()) {
            Ok(orgs) => orgs,
            Err(error) => {
                tracing::warn!(%error, kind = kind.name(), "the organizations for voice account selection could not be read");
                return vec!["a".to_string()];
            }
        };
        let mut seen = HashSet::new();
        let mut ordered = Vec::new();
        for organization in &organizations {
            for account in kind_accounts(organization, kind.name()) {
                if seen.insert(account.clone()) {
                    ordered.push(account);
                }
            }
        }
        let existing: Vec<String> = ordered
            .into_iter()
            .filter(|account| {
                account == "a" || account_folder(&self.inner.options.home, kind.name(), account).is_some_and(|folder| folder.is_dir())
            })
            .collect();
        if existing.is_empty() {
            return vec!["a".to_string()];
        }
        let (mut qualifying, full): (Vec<String>, Vec<String>) = existing.into_iter().partition(|account| self.can_take(kind, account));
        qualifying.extend(full);
        qualifying
    }

    /// `host_accounts(kind)` paired with each account's config folder (`None`
    /// for `"a"`, meaning the default folder).
    pub(crate) fn host_account_choices(&self, kind: AgentKind) -> Vec<(String, Option<PathBuf>)> {
        self.host_accounts(kind)
            .into_iter()
            .map(|account| {
                let dir = if account == "a" {
                    None
                } else {
                    account_folder(&self.inner.options.home, kind.name(), &account)
                };
                (account, dir)
            })
            .collect()
    }

    /// Records a usage-limit hit seen during a voice talk, summary or search
    /// so subsequent talks and chats skip the full account until reset.
    pub(crate) fn record_voice_limit(&self, kind: AgentKind, account: &str, window: &str, resets_at_ms: Option<u64>) {
        let window = if window.is_empty() {
            match kind {
                AgentKind::Codex => "codex:primary:300",
                _ => "five_hour",
            }
        } else {
            window
        };
        let status = match kind {
            AgentKind::Codex => "limited",
            _ => "rejected",
        };
        let row = LimitSampleRow {
            ts_ms: now_ms(),
            account: account.to_string(),
            agent: kind.name().to_string(),
            window: window.to_string(),
            used_percent: Some(100.0),
            resets_at_ms: resets_at_ms.filter(|ms| *ms > 0),
            status: status.to_string(),
            source: "event".to_string(),
            trigger: "voice".to_string(),
            chat_id: None,
            turn_id: None,
        };
        let rows = UsageRows {
            limits: vec![row],
            ..UsageRows::default()
        };
        if let Err(error) = self.store(|s| s.insert_usage(&rows)) {
            tracing::warn!(%error, kind = kind.name(), account, "a voice usage limit could not be recorded");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample(window: &str, ts_ms: u64, percent: Option<f64>, status: &str, resets_at_ms: Option<u64>) -> LimitSampleRow {
        LimitSampleRow {
            ts_ms,
            account: "b".to_string(),
            agent: AGENT.to_string(),
            window: window.to_string(),
            used_percent: percent,
            resets_at_ms,
            status: status.to_string(),
            source: "event".to_string(),
            trigger: "event".to_string(),
            chat_id: None,
            turn_id: None,
        }
    }

    const NOW: u64 = 10_000_000;

    fn fresh_ms() -> u64 {
        LIMIT_SAMPLE_FRESH.as_millis() as u64
    }

    #[test]
    fn e46_the_encoded_folder_is_the_one_of_claude() {
        assert_eq!(
            encoded_folder(Path::new("/Users/ana/bastion/w/0f3a_b.c d/é")),
            "-Users-ana-bastion-w-0f3a-b-c-d--"
        );
        assert_eq!(config_folder(Path::new("/home/ana"), "a"), PathBuf::from("/home/ana/.claude"));
        assert_eq!(config_folder(Path::new("/home/ana"), "b"), PathBuf::from("/home/ana/.claude-b"));
    }

    #[test]
    fn e46_an_account_qualifies_by_its_newest_fresh_sample_of_each_window() {
        let fresh = |samples: Vec<LimitSampleRow>| fresh_windows(samples, NOW);
        // No sample at all, and only old ones.
        assert!(qualifies(&fresh(vec![])));
        let old = NOW - fresh_ms();
        assert!(qualifies(&fresh(vec![sample("five_hour", old, Some(100.0), "rejected", None)])));
        // A fresh full window, by its percent or by its status.
        assert!(!qualifies(&fresh(vec![sample("five_hour", old + 1, Some(100.0), "allowed", None)])));
        assert!(!qualifies(&fresh(vec![sample("five_hour", NOW, None, "rejected", None)])));
        assert!(!qualifies(&fresh(vec![sample(
            "Current session",
            NOW,
            Some(40.0),
            "limited",
            None
        )])));
        assert!(qualifies(&fresh(vec![sample(
            "five_hour",
            NOW,
            Some(99.9),
            "allowed_warning",
            None
        )])));
        // A percent that is not known says nothing against the account.
        assert!(qualifies(&fresh(vec![sample("five_hour", NOW, None, "allowed", None)])));
        // The newest sample of a window counts, of any source and name:
        // the probe saw the window free after the event that rejected.
        let both = vec![
            sample("five_hour", NOW - 5_000, None, "rejected", None),
            sample("Current session", NOW - 1_000, Some(3.0), "ok", None),
        ];
        assert!(qualifies(&fresh(both)));
        // Each window counts: one full window is enough.
        let weekly = vec![
            sample("Current session", NOW, Some(3.0), "ok", None),
            sample("seven_day", NOW - 9_000, Some(100.0), "rejected", None),
        ];
        assert!(!qualifies(&fresh(weekly)));
    }

    #[test]
    fn e46_the_reset_is_the_earliest_of_the_full_windows() {
        let fresh = fresh_windows(
            vec![
                sample("five_hour", NOW, Some(100.0), "rejected", Some(NOW + 7_000)),
                sample("seven_day", NOW, Some(100.0), "rejected", Some(NOW + 5_000)),
                // Not full: its reset does not count.
                sample("seven_day_opus", NOW, Some(10.0), "allowed", Some(NOW + 1_000)),
            ],
            NOW,
        );
        assert_eq!(earliest_reset(&fresh), NOW + 5_000);
        assert_eq!(earliest_reset(&[sample("five_hour", NOW, Some(100.0), "rejected", None)]), 0);
        assert_eq!(earliest_reset(&[sample("five_hour", NOW, Some(100.0), "rejected", Some(0))]), 0);
        assert_eq!(earliest_reset(&[]), 0);
    }

    #[test]
    fn t23_an_account_has_room_when_its_last_full_window_resets() {
        let fresh = fresh_windows(
            vec![
                sample("five_hour", NOW, Some(100.0), "rejected", Some(NOW + 7_000)),
                sample("seven_day", NOW, Some(100.0), "rejected", Some(NOW + 5_000)),
                sample("seven_day_opus", NOW, Some(10.0), "allowed", Some(NOW + 9_000)),
            ],
            NOW,
        );
        assert_eq!(ready_at(&fresh), NOW + 7_000);
        assert_eq!(ready_at(&[sample("five_hour", NOW, Some(100.0), "rejected", None)]), 0);
        assert_eq!(ready_at(&[]), 0);
    }

    #[test]
    fn e46_a_full_window_counts_until_its_reset() {
        let fresh = |samples: Vec<LimitSampleRow>| fresh_windows(samples, NOW);
        let old = NOW - fresh_ms() * 2;
        // Full with a reset ahead: the account is skipped, however old the sample.
        assert!(!qualifies(&fresh(vec![sample(
            "five_hour",
            old,
            Some(100.0),
            "rejected",
            Some(NOW + 1)
        )])));
        assert!(!qualifies(&fresh(vec![sample("seven_day", old, None, "limited", Some(NOW + 1))])));
        // At the reset, or with no reset known, an old sample says nothing.
        assert!(qualifies(&fresh(vec![sample(
            "five_hour",
            old,
            Some(100.0),
            "rejected",
            Some(NOW)
        )])));
        assert!(qualifies(&fresh(vec![sample("five_hour", old, Some(100.0), "rejected", None)])));
        // An old sample with room says nothing either.
        assert!(fresh(vec![sample("five_hour", old, Some(40.0), "allowed", Some(NOW + 1))]).is_empty());
        // A newer sample of the window wins over an older full one.
        let newer = vec![
            sample("five_hour", old, Some(100.0), "rejected", Some(NOW + 1)),
            sample("Current session", old + 1, Some(2.0), "ok", Some(NOW + 1)),
        ];
        assert!(qualifies(&fresh(newer)));
        // A fresh full sample whose reset passed says nothing (9.4).
        assert!(qualifies(&fresh(vec![sample(
            "five_hour",
            NOW - 1,
            Some(100.0),
            "rejected",
            Some(NOW)
        )])));
        assert!(!qualifies(&fresh(vec![sample(
            "five_hour",
            NOW - 1,
            Some(100.0),
            "rejected",
            Some(0)
        )])));
        // The wait of a chat gets the reset of an old full window.
        assert_eq!(
            earliest_reset(&fresh(vec![sample("five_hour", old, Some(100.0), "rejected", Some(NOW + 9))])),
            NOW + 9
        );
    }

    #[test]
    fn e46_a_chat_goes_back_to_the_first_account_before_its_own() {
        let accounts: Vec<String> = ["a", "b", "c"].iter().map(|name| name.to_string()).collect();
        let tried = |names: &[&str]| names.iter().map(|name| name.to_string()).collect::<HashSet<String>>();
        let all = |_: &str| true;
        assert_eq!(earlier_account(&accounts, "c", &tried(&[]), all), Some("a".to_string()));
        assert_eq!(earlier_account(&accounts, "c", &tried(&["a"]), all), Some("b".to_string()));
        assert_eq!(
            earlier_account(&accounts, "c", &tried(&[]), |name| name != "a"),
            Some("b".to_string())
        );
        // Never to an account after its own, nor to its own.
        assert_eq!(earlier_account(&accounts, "a", &tried(&[]), all), None);
        assert_eq!(earlier_account(&accounts, "b", &tried(&[]), |name| name != "a"), None);
        // An account that is not in the list has none before it.
        assert_eq!(earlier_account(&accounts, "x", &tried(&[]), all), None);
    }

    #[test]
    fn e46_the_next_account_wraps_around_once() {
        let accounts: Vec<String> = ["a", "b", "c"].iter().map(|name| name.to_string()).collect();
        let tried = |names: &[&str]| names.iter().map(|name| name.to_string()).collect::<HashSet<String>>();
        let all = |_: &str| true;
        assert_eq!(next_account(&accounts, "a", &tried(&["a"]), all), Some("b".to_string()));
        assert_eq!(next_account(&accounts, "b", &tried(&["a", "b"]), all), Some("c".to_string()));
        // After the last one the look goes on from the first.
        assert_eq!(next_account(&accounts, "c", &tried(&["c"]), all), Some("a".to_string()));
        assert_eq!(
            next_account(&accounts, "b", &tried(&["b"]), |name| name != "c"),
            Some("a".to_string())
        );
        // Each account at most once, and never the current one.
        assert_eq!(next_account(&accounts, "c", &tried(&["a", "b", "c"]), all), None);
        assert_eq!(next_account(&accounts, "b", &tried(&[]), |name| name == "b"), None);
        assert_eq!(next_account(&accounts[..1], "a", &tried(&[]), all), None);
        assert_eq!(next_account(&[], "a", &tried(&[]), all), None);
        // The current account is not in the list: from the first.
        assert_eq!(next_account(&accounts[1..], "a", &tried(&["a"]), all), Some("b".to_string()));
    }

    fn write(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().expect("a parent")).expect("folder");
        std::fs::write(path, text).expect("write");
    }

    #[test]
    fn e46_the_transcript_is_copied_over_an_older_copy() {
        let temp = tempfile::tempdir().expect("temp dir");
        let (from, to) = (temp.path().join(".claude"), temp.path().join(".claude-b"));
        let folder = Path::new("/w/one two");
        let dir = "projects/-w-one-two";
        write(&from.join(dir).join("s-1.jsonl"), "turn 1\nturn 2\n");
        write(&from.join(dir).join("s-1/tool-results/7.txt"), "new");
        std::os::unix::fs::symlink("/etc/hosts", from.join(dir).join("s-1/link")).expect("link");
        // The other account has an older copy, of a change before.
        write(&to.join(dir).join("s-1.jsonl"), "turn 1\n");
        write(&to.join(dir).join("s-1/gone.txt"), "old");
        write(&to.join(dir).join("other.jsonl"), "another session");

        assert_eq!(copy_transcript(&from, &to, folder, "s-1").expect("copy"), Copied::Done);
        let read = |path: &str| std::fs::read_to_string(to.join(dir).join(path)).expect("read");
        assert_eq!(read("s-1.jsonl"), "turn 1\nturn 2\n");
        assert_eq!(read("s-1/tool-results/7.txt"), "new");
        assert!(
            !to.join(dir).join("s-1/gone.txt").exists(),
            "the folder is the one of the old account"
        );
        assert_eq!(
            std::fs::read_link(to.join(dir).join("s-1/link")).expect("a link"),
            PathBuf::from("/etc/hosts")
        );
        assert_eq!(read("other.jsonl"), "another session");
        // The old account keeps its own, and no temporary name stays.
        assert_eq!(
            std::fs::read_to_string(from.join(dir).join("s-1.jsonl")).expect("read"),
            "turn 1\nturn 2\n"
        );
        let mut names: Vec<String> = std::fs::read_dir(to.join(dir))
            .expect("list")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        assert_eq!(names, ["other.jsonl", "s-1", "s-1.jsonl"]);
        // Again, with nothing new: the same.
        assert_eq!(copy_transcript(&from, &to, folder, "s-1").expect("copy"), Copied::Done);
        assert_eq!(read("s-1.jsonl"), "turn 1\nturn 2\n");
    }

    #[test]
    fn e46_the_transcript_goes_to_an_account_with_no_folder_yet() {
        let temp = tempfile::tempdir().expect("temp dir");
        let (from, to) = (temp.path().join(".claude-b"), temp.path().join(".claude-c"));
        write(&from.join("projects/-w/s-1.jsonl"), "turn 1\n");
        // The config folder of an account is never made by the engine.
        let refused = copy_transcript(&from, &to, Path::new("/w"), "s-1").expect_err("no config folder");
        assert_eq!(refused.kind(), io::ErrorKind::NotFound);
        assert!(!to.exists());
        std::fs::create_dir(&to).expect("the account logged in");
        assert_eq!(copy_transcript(&from, &to, Path::new("/w"), "s-1").expect("copy"), Copied::Done);
        assert_eq!(std::fs::read_to_string(to.join("projects/-w/s-1.jsonl")).expect("read"), "turn 1\n");
        assert!(!to.join("projects/-w/s-1").exists(), "no folder of the session: none is made");
        // No transcript of that session: nothing to copy.
        assert_eq!(copy_transcript(&from, &to, Path::new("/w"), "s-2").expect("copy"), Copied::Missing);
        assert_eq!(
            copy_transcript(&from, &to, Path::new("/other"), "s-1").expect("copy"),
            Copied::Missing
        );
    }

    #[test]
    fn e46_linked_config_folders_are_not_copied() {
        // The layout of the 16: `projects` of account b is a link to the
        // one of account a.
        let temp = tempfile::tempdir().expect("temp dir");
        let (from, to) = (temp.path().join(".claude"), temp.path().join(".claude-b"));
        write(&from.join("projects/-w/s-1.jsonl"), "turn 1\n");
        write(&from.join("projects/-w/s-1/notes.txt"), "kept");
        std::fs::create_dir_all(&to).expect("folder");
        std::os::unix::fs::symlink(from.join("projects"), to.join("projects")).expect("link");
        for (one, other) in [(&from, &to), (&to, &from)] {
            assert_eq!(copy_transcript(one, other, Path::new("/w"), "s-1").expect("copy"), Copied::Same);
        }
        assert_eq!(
            std::fs::read_to_string(from.join("projects/-w/s-1.jsonl")).expect("read"),
            "turn 1\n"
        );
        assert_eq!(
            std::fs::read_to_string(from.join("projects/-w/s-1/notes.txt")).expect("read"),
            "kept"
        );
        // A link of the folder of one project only, with no file under the
        // new account yet... the file is there through the link: the same.
        let (third, dir) = (temp.path().join(".claude-c"), "projects/-w");
        std::fs::create_dir_all(third.join("projects")).expect("folder");
        std::os::unix::fs::symlink(from.join(dir), third.join(dir)).expect("link");
        assert_eq!(copy_transcript(&from, &third, Path::new("/w"), "s-1").expect("copy"), Copied::Same);
        // The same account twice.
        assert_eq!(copy_transcript(&from, &from, Path::new("/w"), "s-1").expect("copy"), Copied::Same);
    }

    #[test]
    fn e46_a_session_id_that_is_no_file_name_is_refused() {
        let temp = tempfile::tempdir().expect("temp dir");
        let (from, to) = (temp.path().join("from"), temp.path().join("to"));
        write(&temp.path().join("secret.jsonl"), "not a transcript");
        for session in ["", "../../secret", "a/b", "..", "s 1"] {
            let refused = copy_transcript(&from, &to, Path::new("/w"), session).expect_err("refused");
            assert_eq!(refused.kind(), io::ErrorKind::InvalidInput, "{session:?}");
        }
        assert!(!to.exists());
    }

    /// Checker finding 3. The two names that the copy reads under the old
    /// account are followed when the agent made them links: what a link
    /// points at, anywhere on the disk, lands in the config folder of the
    /// new account. The doc of `copy_folder` says that the copy never
    /// reads what a link of the agent points at: that holds one level down
    /// only.
    #[test]
    fn e46_checker_a_transcript_that_is_a_link_is_not_followed() {
        let temp = tempfile::tempdir().expect("temp dir");
        let (from, to) = (temp.path().join(".claude"), temp.path().join(".claude-b"));
        write(&temp.path().join("outside/key.txt"), "a secret");
        write(&from.join("projects/-w/keep"), "");
        std::os::unix::fs::symlink(temp.path().join("outside/key.txt"), from.join("projects/-w/s-1.jsonl")).expect("link");
        std::os::unix::fs::symlink(temp.path().join("outside"), from.join("projects/-w/s-1")).expect("link");
        let _ = copy_transcript(&from, &to, Path::new("/w"), "s-1");
        assert!(
            std::fs::read_to_string(to.join("projects/-w/s-1.jsonl")).is_err(),
            "the file that the link names was copied as the transcript"
        );
        assert!(
            !to.join("projects/-w/s-1/key.txt").exists(),
            "the folder that the link names was copied as the files of the session"
        );
    }

    const THREAD: &str = "01a1d054-29c4-76b3-ae9f-7d7e6775e80c";

    #[test]
    fn e61_a_session_of_codex_is_a_uuid() {
        assert!(is_uuid(THREAD));
        assert!(is_uuid("11111111-2222-4333-8444-555555555555"));
        for bad in [
            "",
            "01a1d054-29c4-76b3-ae9f-7d7e6775e80",
            "01a1d054-29c4-76b3-ae9f-7d7e6775e80cc",
            "01a1d05429c4-76b3-ae9f-7d7e-6775e80c",
            "01a1d054-29c4-76b3-ae9f-7d7e6775e80g",
            "../../../etc/passwd-aaaa-bbbb-cccc-dd",
            "01a1d054-29c4-76b3-ae9f-7d7e6775e8*c",
        ] {
            assert!(!is_uuid(bad), "{bad:?}");
        }
    }

    #[test]
    fn e61_the_session_file_of_a_thread_is_found_by_the_end_of_its_name() {
        let temp = tempfile::tempdir().expect("temp dir");
        let home = temp.path().join(".codex");
        // No `sessions` folder: none.
        assert_eq!(find_codex_session(&home, THREAD).expect("read"), None);
        let name = format!("rollout-2026-11-12T09-00-00-{THREAD}.jsonl");
        // The ID in the middle of a name, a folder that is no digits, a
        // fourth level, and a link: none of them is the file.
        write(&home.join(format!("sessions/2026/11/12/rollout-x-{THREAD}-old.jsonl")), "middle");
        write(&home.join(format!("sessions/2026/old/12/{name}")), "not digits");
        write(&home.join(format!("sessions/2026/11/12/13/{name}")), "too deep");
        std::os::unix::fs::symlink(
            temp.path().join("elsewhere"),
            home.join(format!("sessions/2026/11/12/link-{THREAD}.jsonl")),
        )
        .expect("a link");
        assert_eq!(find_codex_session(&home, THREAD).expect("read"), None, "no match");
        write(&home.join(format!("sessions/2026/11/13/{name}")), "the thread");
        assert_eq!(
            find_codex_session(&home, THREAD).expect("read"),
            Some(PathBuf::from(format!("sessions/2026/11/13/{name}")))
        );
        assert_eq!(
            find_codex_session(&home, "11111111-2222-4333-8444-555555555555").expect("read"),
            None
        );
    }

    #[test]
    fn e61_the_session_file_is_copied_to_the_same_path_of_the_new_account() {
        let temp = tempfile::tempdir().expect("temp dir");
        let (from, to) = (temp.path().join(".codex"), temp.path().join(".codex-b"));
        let relative = format!("sessions/2026/11/12/rollout-t-{THREAD}.jsonl");
        write(&from.join(&relative), "turn 1\nturn 2\n");
        // The config folder of the new account is never made.
        let refused = copy_codex_session(&from, &to, THREAD).expect_err("no folder of b");
        assert_eq!(refused.kind(), io::ErrorKind::NotFound);
        std::fs::create_dir(&to).expect("b logged in");
        write(&to.join(&relative), "turn 1\n");
        assert_eq!(copy_codex_session(&from, &to, THREAD).expect("copy"), Copied::Done);
        assert_eq!(std::fs::read_to_string(to.join(&relative)).expect("read"), "turn 1\nturn 2\n");
        let names: Vec<String> = std::fs::read_dir(to.join("sessions/2026/11/12"))
            .expect("read")
            .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, [format!("rollout-t-{THREAD}.jsonl")], "no temporary name stays");
        assert_eq!(
            copy_codex_session(&from, &to, "11111111-2222-4333-8444-555555555555").expect("copy"),
            Copied::Missing
        );
        let refused = copy_codex_session(&from, &to, "not-a-uuid").expect_err("no UUID");
        assert_eq!(refused.kind(), io::ErrorKind::InvalidInput);
        assert_eq!(copy_codex_session(&from, &from, THREAD).expect("copy"), Copied::Same);
        assert_eq!(codex_folder(Path::new("/h"), "a"), Some(PathBuf::from("/h/.codex")));
        assert_eq!(codex_folder(Path::new("/h"), "b"), Some(PathBuf::from("/h/.codex-b")));
        assert_eq!(codex_folder(Path::new("/h"), "../x"), None);
    }

    /// E61 round 2, item 14 (13.2: a new file and a rename): a session
    /// file of the new account that is a link to another file, symbolic or
    /// hard, is replaced by the copy; the file that it named stays as it
    /// was. A copy in place would write through the link.
    #[test]
    fn e61_the_copy_never_writes_through_a_link_of_the_new_account() {
        for hard in [false, true] {
            let temp = tempfile::tempdir().expect("temp dir");
            let (from, to) = (temp.path().join(".codex"), temp.path().join(".codex-b"));
            let relative = format!("sessions/2026/11/12/rollout-t-{THREAD}.jsonl");
            write(&from.join(&relative), "turn 1\nturn 2\n");
            let sentinel = temp.path().join("sentinel.txt");
            write(&sentinel, "keep me\n");
            std::fs::create_dir_all(to.join("sessions/2026/11/12")).expect("folders");
            match hard {
                false => std::os::unix::fs::symlink(&sentinel, to.join(&relative)).expect("a link"),
                true => std::fs::hard_link(&sentinel, to.join(&relative)).expect("a hard link"),
            }
            assert_eq!(copy_codex_session(&from, &to, THREAD).expect("copy"), Copied::Done);
            assert_eq!(
                std::fs::read_to_string(&sentinel).expect("read"),
                "keep me\n",
                "written through the link (hard: {hard})"
            );
            let meta = std::fs::symlink_metadata(to.join(&relative)).expect("the copy");
            assert!(meta.is_file(), "the link is replaced by a file");
            assert_eq!(std::fs::read_to_string(to.join(&relative)).expect("read"), "turn 1\nturn 2\n");
        }
    }

    /// E61 round 2, item 14 (13.2: the walk follows no link): a link to a
    /// real folder of digits, at each of the three levels, and a link to a
    /// real file with the name of the session, are not the session file.
    #[test]
    fn e61_the_walk_of_the_sessions_follows_no_link() {
        let temp = tempfile::tempdir().expect("temp dir");
        let home = temp.path().join(".codex");
        let name = format!("rollout-2026-11-12T09-00-00-{THREAD}.jsonl");
        // Real folders and a real file outside `sessions`.
        let elsewhere = temp.path().join("elsewhere");
        write(&elsewhere.join(format!("2026/11/12/{name}")), "a year by a link");
        write(&elsewhere.join("file.jsonl"), "a file by a link");
        std::fs::create_dir_all(home.join("sessions/2025/01/02")).expect("folders");
        std::os::unix::fs::symlink(elsewhere.join("2026"), home.join("sessions/2026")).expect("a year");
        std::os::unix::fs::symlink(elsewhere.join("2026/11"), home.join("sessions/2025/11")).expect("a month");
        std::os::unix::fs::symlink(elsewhere.join("2026/11/12"), home.join("sessions/2025/01/12")).expect("a day");
        std::os::unix::fs::symlink(elsewhere.join("file.jsonl"), home.join(format!("sessions/2025/01/02/{name}"))).expect("a file");
        assert_eq!(find_codex_session(&home, THREAD).expect("read"), None, "a link was followed");
        assert!(matches!(
            copy_codex_session(&home, &temp.path().join(".codex-b"), THREAD),
            Ok(Copied::Missing)
        ));
    }

    #[test]
    fn e64_kind_samples_keeps_two_samples_of_one_window_at_the_same_moment() {
        let mut one = sample("codex:primary:300", NOW - 1_000, Some(20.0), "allowed", None);
        one.agent = "codex".to_string();
        let mut two = sample("codex:primary:300", NOW - 1_000, Some(30.0), "allowed", None);
        two.agent = "codex".to_string();
        let kept = kind_samples(vec![one, two], "codex", "b", NOW);
        assert_eq!(kept.len(), 2, "both of the same window and moment stay, as fresh_windows does");
    }

    #[test]
    fn e64_account_folder_of_codex_and_an_account_with_a_space() {
        assert_eq!(
            account_folder(Path::new("/home/ana"), "codex", "my work"),
            Some(PathBuf::from("/home/ana/.codex-my work"))
        );
    }

    #[test]
    fn e64_kind_accounts_keeps_a_repeated_name_in_its_order() {
        let account = |agent: &str, name: &str, id: &str| bastion_protocol::pb::AgentAccount {
            account_id: id.to_string(),
            agent: agent.to_string(),
            name: name.to_string(),
        };
        let organization = bastion_protocol::pb::Organization {
            accounts: vec![
                account("codex", "a", "one"),
                account("codex", "a", "two"),
                account("codex", "b", "three"),
            ],
            ..Default::default()
        };
        assert_eq!(kind_accounts(&organization, "codex"), ["a", "a", "b"]);
    }

    async fn test_engine() -> (tempfile::TempDir, Engine) {
        let dir = tempfile::Builder::new().prefix("pw2309a").tempdir_in("/tmp").expect("temp dir");
        let paths = bastion_core::Paths::new(dir.path().join("root"));
        std::fs::create_dir_all(dir.path().join("root/state")).expect("state");
        let store: bastion_store::SharedStore = std::sync::Arc::new(std::sync::Mutex::new(
            bastion_store::Store::open(&paths.store(), 1_000).expect("store"),
        ));
        let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.store = Some(store.clone());
        let registry = bastion_term::registry::Registry::load(options).await.expect("the registry");
        let engine = Engine::start(crate::engine::EngineOptions {
            paths,
            store,
            registry,
            tools: Err(EngineError::not_found("no tools")),
            home: dir.path().join("home"),
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (dir, engine)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_host_accounts_orders_qualifying_first_and_skips_missing_folders() {
        let (dir, engine) = test_engine().await;
        let home = dir.path().join("home");
        std::fs::create_dir_all(home.join(".claude-b")).expect("claude-b");
        engine
            .store(|s| {
                let mut org = s.first_organization()?;
                org.accounts = vec![
                    bastion_protocol::pb::AgentAccount {
                        account_id: "1".into(),
                        agent: "claude".into(),
                        name: "a".into(),
                    },
                    bastion_protocol::pb::AgentAccount {
                        account_id: "2".into(),
                        agent: "claude".into(),
                        name: "b".into(),
                    },
                    bastion_protocol::pb::AgentAccount {
                        account_id: "3".into(),
                        agent: "claude".into(),
                        name: "c".into(),
                    },
                ];
                s.update_organization(&org)?;
                s.insert_usage(&UsageRows {
                    limits: vec![LimitSampleRow {
                        ts_ms: now_ms(),
                        account: "a".into(),
                        agent: "claude".into(),
                        window: "five_hour".into(),
                        used_percent: Some(100.0),
                        resets_at_ms: Some(now_ms() + 60_000),
                        status: "rejected".into(),
                        source: "event".into(),
                        trigger: "event".into(),
                        chat_id: None,
                        turn_id: None,
                    }],
                    ..UsageRows::default()
                })
            })
            .expect("setup org");

        assert_eq!(engine.host_accounts(AgentKind::Claude), ["b", "a"]);
        assert_eq!(
            engine.host_account_choices(AgentKind::Claude),
            [("b".to_string(), Some(home.join(".claude-b"))), ("a".to_string(), None),]
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_record_voice_limit_marks_account_full_for_future_picks() {
        let (dir, engine) = test_engine().await;
        let home = dir.path().join("home");
        std::fs::create_dir_all(home.join(".claude-b")).expect("claude-b");
        std::fs::create_dir_all(home.join(".codex-b")).expect("codex-b");
        engine
            .store(|s| {
                let mut org = s.first_organization()?;
                org.accounts = vec![
                    bastion_protocol::pb::AgentAccount {
                        account_id: "1".into(),
                        agent: "claude".into(),
                        name: "a".into(),
                    },
                    bastion_protocol::pb::AgentAccount {
                        account_id: "2".into(),
                        agent: "claude".into(),
                        name: "b".into(),
                    },
                    bastion_protocol::pb::AgentAccount {
                        account_id: "3".into(),
                        agent: "codex".into(),
                        name: "a".into(),
                    },
                    bastion_protocol::pb::AgentAccount {
                        account_id: "4".into(),
                        agent: "codex".into(),
                        name: "b".into(),
                    },
                ];
                s.update_organization(&org)
            })
            .expect("orgs");

        assert_eq!(engine.host_accounts(AgentKind::Claude), ["a", "b"]);
        assert_eq!(engine.host_accounts(AgentKind::Codex), ["a", "b"]);

        engine.record_voice_limit(AgentKind::Codex, "a", "codex:primary:300", Some(now_ms() + 60_000));
        assert_eq!(engine.host_accounts(AgentKind::Codex), ["b", "a"]);
        assert_eq!(engine.host_accounts(AgentKind::Claude), ["a", "b"]);

        engine.record_voice_limit(AgentKind::Claude, "a", "five_hour", Some(now_ms() + 60_000));
        assert_eq!(engine.host_accounts(AgentKind::Claude), ["b", "a"]);
    }
}
