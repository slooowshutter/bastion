//! Card E46. The account of a chat (CONTRACTS-6.md section 9): the copy of
//! the transcript of a session from one config folder to another (9.1),
//! and which account comes next at a limit (9.2).
//!
//! Every look at the accounts of an organization and at their limit
//! samples is in this file: `Engine::claude_accounts` and
//! `Engine::fresh_limits`. Part 5 keys the samples by the agent and the
//! account: that change is here.

use std::collections::{HashMap, HashSet};
use std::io;
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::LIMIT_SAMPLE_FRESH;
use pitwall_store::LimitSampleRow;

use super::{AGENT, config_dir};
use crate::engine::{Engine, now_ms};

/// The config folder of an account of `claude`, as a folder of the disk:
/// the default folder `<home>/.claude` for the alias `a` (CONTRACTS-3.md 3.2).
pub(super) fn config_folder(home: &Path, account: &str) -> PathBuf {
    config_dir(home, account).unwrap_or_else(|| home.join(".claude"))
}

/// The name that Claude gives the folder of the transcripts of a working
/// folder: every character that is not an ASCII letter or digit is `-`.
pub(super) fn encoded_folder(folder: &Path) -> String {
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

/// Copies a folder with what it holds. A link is made again as a link: the
/// copy never reads what a link of the agent points at.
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
/// `folder` is the absolute folder of the workspace. Blocking.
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
    if !source.is_file() {
        return Ok(Copied::Missing);
    }
    if same_place(&source, &target) {
        return Ok(Copied::Same);
    }
    std::fs::create_dir_all(&target_dir)?;
    let new_file = target_dir.join(format!(".pitwall-copy-{name}"));
    remove(&new_file)?;
    std::fs::copy(&source, &new_file)?;
    std::fs::rename(&new_file, &target)?;

    // The files of the session that the agent keeps beside the transcript.
    let (source, target) = (source_dir.join(session), target_dir.join(session));
    if source.is_dir() {
        let (new_folder, old_folder) = (
            target_dir.join(format!(".pitwall-copy-{session}")),
            target_dir.join(format!(".pitwall-old-{session}")),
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

/// The standard window of a native window name (the table of CONTRACTS-6.md
/// 10.2).
// ponytail: `pitwall_store::usage_query::standard_window` is the one place
// of this table, and card E47 builds it. Until that card is merged it is
// `not_built`: this is the same table. Call that function here then, and
// delete this one.
fn standard_window(native: &str) -> String {
    let weekly = |rest: &str| (!rest.is_empty()).then(|| format!("weekly_{}", rest.to_lowercase()));
    match native {
        "five_hour" | "Current session" => "session".to_string(),
        "seven_day" | "Current week (all models)" => "weekly_all".to_string(),
        _ => native
            .strip_prefix("seven_day_")
            .and_then(weekly)
            .or_else(|| {
                native
                    .strip_prefix("Current week (")
                    .and_then(|rest| rest.strip_suffix(')'))
                    .and_then(weekly)
            })
            .unwrap_or_else(|| native.to_string()),
    }
}

/// Of the samples of one account: for each standard window, its newest
/// samples that are newer than `LIMIT_SAMPLE_FRESH`, of any source. Two
/// samples of one window at the same moment both stay.
pub(super) fn fresh_windows(samples: Vec<LimitSampleRow>, now_ms: u64) -> Vec<LimitSampleRow> {
    let fresh_ms = u64::try_from(LIMIT_SAMPLE_FRESH.as_millis()).unwrap_or(u64::MAX);
    let mut newest: HashMap<String, Vec<LimitSampleRow>> = HashMap::new();
    for sample in samples {
        if sample.ts_ms.saturating_add(fresh_ms) <= now_ms {
            continue;
        }
        let window = newest.entry(standard_window(&sample.window)).or_default();
        match window.first().map(|kept| kept.ts_ms.cmp(&sample.ts_ms)) {
            Some(std::cmp::Ordering::Greater) => {}
            Some(std::cmp::Ordering::Equal) => window.push(sample),
            _ => *window = vec![sample],
        }
    }
    newest.into_values().flatten().collect()
}

/// A sample says that its window is used up: a known percent of 100 or
/// more, or the status `rejected` or `limited`.
fn is_full(sample: &LimitSampleRow) -> bool {
    sample.used_percent.is_some_and(|percent| percent >= 100.0) || matches!(sample.status.as_str(), "rejected" | "limited")
}

/// An account can take a chat at a limit when no fresh window of it is
/// full. An account with no fresh sample at all qualifies (9.2).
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

impl Engine {
    /// The names of the accounts of the organization of a workspace for
    /// `claude`, in their order, and whether a chat changes its account by
    /// itself at a limit (`Organization.account_change`: `automatic`, also
    /// when empty).
    pub(super) fn claude_accounts(&self, workspace_id: &str) -> Result<(Vec<String>, bool), EngineError> {
        let workspace = self.workspace(workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let Some(organization) = self.store(|s| s.organization(&project.organization_id))? else {
            return Ok((Vec::new(), true));
        };
        let automatic = organization.account_change != "manual";
        let names = organization
            .accounts
            .into_iter()
            .filter(|account| account.agent == AGENT)
            .map(|account| account.name)
            .collect();
        Ok((names, automatic))
    }

    /// The fresh limit samples of one account of `claude`: `fresh_windows`
    /// of what the store holds. A store that does not answer gives none,
    /// with a line in the log: the account then counts as one with no sample.
    pub(super) fn fresh_limits(&self, account: &str) -> Vec<LimitSampleRow> {
        match self.store(|s| s.latest_limits()) {
            Ok(samples) => fresh_windows(
                samples
                    .into_iter()
                    .filter(|sample| sample.agent == AGENT && sample.account == account)
                    .collect(),
                now_ms(),
            ),
            Err(error) => {
                tracing::error!(%error, account, "the limit samples of an account could not be read");
                Vec::new()
            }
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
            encoded_folder(Path::new("/Users/ana/pitwall/w/0f3a_b.c d/é")),
            "-Users-ana-pitwall-w-0f3a-b-c-d--"
        );
        assert_eq!(config_folder(Path::new("/home/ana"), "a"), PathBuf::from("/home/ana/.claude"));
        assert_eq!(config_folder(Path::new("/home/ana"), "b"), PathBuf::from("/home/ana/.claude-b"));
    }

    #[test]
    fn e46_the_standard_window_is_the_table_of_the_contract() {
        for (native, standard) in [
            ("five_hour", "session"),
            ("Current session", "session"),
            ("seven_day", "weekly_all"),
            ("Current week (all models)", "weekly_all"),
            ("seven_day_opus", "weekly_opus"),
            ("Current week (Fable)", "weekly_fable"),
            ("seven_day_", "seven_day_"),
            ("Current week", "Current week"),
            ("opus_daily", "opus_daily"),
            ("", ""),
        ] {
            assert_eq!(standard_window(native), standard, "{native:?}");
        }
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
}
