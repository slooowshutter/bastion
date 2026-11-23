//! What the disk says an agent loads (CONTRACTS-12.md 9.2): skills, the
//! hook events of settings files, the synced plugins of Claude; and the
//! short commands of an agent (`claude plugin …`, `opencode debug config`).
//! The readers of the disk block: the caller runs them in `spawn_blocking`.

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use pitwall_protocol::pb;
use serde_json::Value;

/// The folders a relative folder of 9.2 starts from.
#[derive(Clone)]
pub(super) struct Places {
    pub(super) home: PathBuf,
    /// The workspace's folder, when the inventory is of a workspace.
    pub(super) workspace: Option<PathBuf>,
}

impl Places {
    /// `<workspace>/…` inside the workspace's folder, `~/…` inside the home
    /// folder, else empty: never a path of the host as it is.
    pub(super) fn relative(&self, path: &Path) -> String {
        let shown = |base: &Path, word: &str| {
            let rest = path.strip_prefix(base).ok()?;
            Some(format!("{word}/{}", rest.to_string_lossy()))
        };
        self.workspace
            .as_deref()
            .and_then(|workspace| shown(workspace, "<workspace>"))
            .or_else(|| shown(&self.home, "~"))
            .unwrap_or_default()
    }
}

/// Each `<root>/<dir>/<name>/SKILL.md` for each of `dirs`, as a skill of
/// `source`, sorted by name in each folder. A folder that is not there
/// gives none; one that cannot be read gives none, with the cause in the log.
pub(super) fn skills(root: &Path, dirs: &[&str], source: &str, places: &Places) -> Vec<pb::AgentSkill> {
    let mut found = Vec::new();
    for dir in dirs {
        let folder = root.join(dir);
        let entries = match std::fs::read_dir(&folder) {
            Ok(entries) => entries,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
            Err(error) => {
                tracing::warn!(%error, folder = %folder.display(), "a folder of skills could not be read");
                continue;
            }
        };
        let mut names: Vec<String> = entries
            .filter_map(|entry| {
                entry
                    .inspect_err(
                        |error| tracing::warn!(%error, folder = %folder.display(), "an entry of a folder of skills could not be read"),
                    )
                    .ok()
            })
            .filter(|entry| entry.path().join("SKILL.md").is_file())
            .map(|entry| entry.file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        found.extend(names.into_iter().map(|name| pb::AgentSkill {
            folder: places.relative(&folder.join(&name)),
            name,
            source: source.to_string(),
        }));
    }
    found
}

/// The keys of the `hooks` object of a settings file, as hooks of
/// `source`. A file that is not there, or not JSON, gives none; one that
/// cannot be read gives none, with the cause in the log.
pub(super) fn settings_hooks(file: &Path, source: &str) -> Vec<pb::AgentHook> {
    let bytes = match std::fs::read(file) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Vec::new(),
        Err(error) => {
            tracing::warn!(%error, file = %file.display(), "a settings file of an agent could not be read: its hooks are not listed");
            return Vec::new();
        }
    };
    let Ok(settings) = serde_json::from_slice::<Value>(&bytes) else {
        tracing::warn!(file = %file.display(), "a settings file of an agent is not JSON: its hooks are not listed");
        return Vec::new();
    };
    settings["hooks"]
        .as_object()
        .map(|hooks| {
            hooks
                .keys()
                .map(|event| pb::AgentHook {
                    event: event.clone(),
                    source: source.to_string(),
                })
                .collect()
        })
        .unwrap_or_default()
}

/// The IDs of the plugins that Claude copied from the claude.ai
/// organization of the account (9.2): each `<config>/plugins/synced/<org>_<user>/<name>/`
/// with `<name>.meta.json` beside it, whose `marketplace_name` gives
/// `<name>@<marketplace>`.
pub(super) fn synced_ids(config: &Path) -> HashSet<String> {
    let mut ids = HashSet::new();
    for group in listed(&config.join("plugins/synced")).into_iter().filter(|group| group.is_dir()) {
        for entry in listed(&group) {
            let file = entry
                .file_name()
                .map(|name| name.to_string_lossy().into_owned())
                .unwrap_or_default();
            let Some(name) = file.strip_suffix(".meta.json") else { continue };
            if !group.join(name).is_dir() {
                continue;
            }
            let meta = match std::fs::read(&entry) {
                Ok(bytes) => serde_json::from_slice::<Value>(&bytes).ok(),
                Err(error) => {
                    tracing::warn!(%error, file = %entry.display(), "the file of a synced plugin could not be read");
                    None
                }
            };
            match meta.as_ref().and_then(|meta| meta["marketplace_name"].as_str()) {
                Some(marketplace) => {
                    ids.insert(format!("{name}@{marketplace}"));
                }
                None => tracing::warn!(file = %entry.display(), "the file of a synced plugin names no marketplace"),
            }
        }
    }
    ids
}

/// The entries of a folder. One that is not there has none; an error of
/// another kind is logged with its cause.
fn listed(folder: &Path) -> Vec<PathBuf> {
    match std::fs::read_dir(folder) {
        Ok(entries) => entries
            .filter_map(|entry| {
                entry
                    .inspect_err(|error| tracing::warn!(%error, folder = %folder.display(), "an entry of a folder could not be read"))
                    .ok()
            })
            .map(|entry| entry.path())
            .collect(),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Vec::new(),
        Err(error) => {
            tracing::warn!(%error, folder = %folder.display(), "a folder of an agent could not be read");
            Vec::new()
        }
    }
}

/// The same folder or file on the disk (after links).
pub(super) fn same_place(a: &Path, b: &Path) -> bool {
    match (std::fs::canonicalize(a), std::fs::canonicalize(b)) {
        (Ok(a), Ok(b)) => a == b,
        _ => a == b,
    }
}

/// What a short command gave.
pub(super) struct Ran {
    pub(super) ok: bool,
    pub(super) stdout: Vec<u8>,
    pub(super) stderr: Vec<u8>,
}

impl Ran {
    /// The last line of what it printed, stderr first: the error of 9.3.
    pub(super) fn last_line(&self) -> String {
        [&self.stderr, &self.stdout]
            .into_iter()
            .find_map(|bytes| {
                String::from_utf8_lossy(bytes)
                    .lines()
                    .rev()
                    .find(|line| !line.trim().is_empty())
                    .map(|line| line.trim().to_string())
            })
            .unwrap_or_default()
    }
}

/// Runs `argv` (no shell) in `cwd` with exactly the variables `env`, no
/// input, in a process group of its own, and waits at most `wait`: then the
/// whole group is killed. The error is for the log: it names no value.
pub(super) async fn run_short(argv: &[String], cwd: &Path, env: &[(String, String)], wait: Duration) -> Result<Ran, String> {
    let (program, args) = argv.split_first().ok_or_else(|| "no program".to_string())?;
    let mut command = tokio::process::Command::new(program);
    command
        .args(args)
        .current_dir(cwd)
        .env_clear()
        .envs(env.iter().map(|(name, value)| (name.as_str(), value.as_str())))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true);
    let child = command.spawn().map_err(|error| format!("{program} did not start: {error}"))?;
    let pid = child.id();
    match tokio::time::timeout(wait, child.wait_with_output()).await {
        Ok(Ok(output)) => Ok(Ran {
            ok: output.status.success(),
            stdout: output.stdout,
            stderr: output.stderr,
        }),
        Ok(Err(error)) => Err(format!("the output of {program} could not be read: {error}")),
        Err(_) => {
            if let Some(group) = pid.and_then(|pid| rustix::process::Pid::from_raw(pid as i32))
                && let Err(error) = rustix::process::kill_process_group(group, rustix::process::Signal::KILL)
                && error != rustix::io::Errno::SRCH
            {
                tracing::warn!(%error, "the group of a command of an agent could not be killed");
            }
            Err(format!("{program} did not end in {} seconds", wait.as_secs()))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().expect("parent")).expect("folders");
        std::fs::write(path, text).expect("write");
    }

    #[test]
    fn e1202_skills_hooks_and_synced_plugins_are_read_from_the_disk() {
        let dir = tempfile::tempdir().expect("temp dir");
        let home = dir.path().join("home");
        let workspace = home.join("Code/w");
        let places = Places {
            home: home.clone(),
            workspace: Some(workspace.clone()),
        };
        write(&home.join(".claude/skills/b/SKILL.md"), "b");
        write(&home.join(".claude/skills/a/SKILL.md"), "a");
        write(&home.join(".claude/skills/no-skill/README.md"), "not a skill");
        write(&workspace.join(".claude/skills/p/SKILL.md"), "p");
        let user = skills(&home.join(".claude"), &["skills"], "user", &places);
        let names: Vec<(&str, &str)> = user.iter().map(|skill| (skill.name.as_str(), skill.folder.as_str())).collect();
        assert_eq!(names, [("a", "~/.claude/skills/a"), ("b", "~/.claude/skills/b")]);
        let project = skills(&workspace.join(".claude"), &["skills"], "project", &places);
        assert_eq!(project[0].folder, "<workspace>/.claude/skills/p");
        assert!(skills(&home.join("none"), &["skills"], "user", &places).is_empty());
        assert_eq!(places.relative(Path::new("/elsewhere/x")), "");

        write(
            &home.join(".claude/settings.json"),
            r#"{"hooks":{"PreToolUse":[],"PostToolUse":[]},"env":{"K":"v"}}"#,
        );
        let hooks = settings_hooks(&home.join(".claude/settings.json"), "user");
        let events: Vec<&str> = hooks.iter().map(|hook| hook.event.as_str()).collect();
        assert_eq!(events.len(), 2);
        assert!(events.contains(&"PreToolUse") && hooks.iter().all(|hook| hook.source == "user"));
        write(&home.join("bad.json"), "{");
        assert!(settings_hooks(&home.join("bad.json"), "user").is_empty());

        let synced = home.join(".claude/plugins/synced/org_user");
        write(&synced.join("sales.meta.json"), r#"{"marketplace_name":"knowledge-work-plugins"}"#);
        write(&synced.join("sales/README.md"), "x");
        write(&synced.join("lonely.meta.json"), r#"{"marketplace_name":"m"}"#);
        let ids = synced_ids(&home.join(".claude"));
        assert_eq!(ids, HashSet::from(["sales@knowledge-work-plugins".to_string()]));
    }

    #[tokio::test]
    async fn e1202_a_short_command_gives_its_output_and_ends_in_time() {
        let dir = tempfile::tempdir().expect("temp dir");
        let sh = |script: &str| vec!["/bin/sh".to_string(), "-c".to_string(), script.to_string()];
        let ran = run_short(
            &sh("echo out; echo first >&2; echo last error >&2; exit 3"),
            dir.path(),
            &[],
            Duration::from_secs(10),
        )
        .await
        .expect("ran");
        assert!(!ran.ok);
        assert_eq!(ran.last_line(), "last error");
        let ran = run_short(
            &sh("printf '%s' \"$X\""),
            dir.path(),
            &[("X".to_string(), "y".to_string())],
            Duration::from_secs(10),
        )
        .await
        .expect("ran");
        assert!(ran.ok && ran.stdout == b"y");
        let started = std::time::Instant::now();
        let error = run_short(&sh("sleep 30 & sleep 30"), dir.path(), &[], Duration::from_millis(300))
            .await
            .err()
            .expect("too slow");
        assert!(error.contains("did not end"), "{error}");
        assert!(started.elapsed() < Duration::from_secs(10));
    }
}
