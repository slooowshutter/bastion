//! Card E27. `list_repos` and `clone_project` (CONTRACTS-2.md sections
//! 3.1 and 5.1). `gh` does the work, with the environment of a login.
//! Card E1703: the steps of a clone on the `host` stream (CONTRACTS-17.md
//! 3.2).

use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Instant;

use bastion_core::EngineError;
use bastion_core::limits::{CLONE_TIMEOUT, COMMAND_STEP_DETAIL_MAX_BYTES, COMMAND_STEPS_EVERY, REPO_LIST_MAX, TOOL_TIMEOUT};
use bastion_protocol::pb::{self, ErrorCode, StartStepState};
use bastion_store::ProjectRow;

use crate::add_open::AddContext;
use crate::tools::{Tools, run, run_with_lines};

/// The steps of a clone (CONTRACTS-17.md 3.2), in their order.
pub const CLONE_STEPS: [&str; 3] = ["check", "clone", "open"];

/// What puts one `command_steps` on the `host` stream.
pub(crate) type SendSteps = Arc<dyn Fn(pb::CommandSteps) + Send + Sync>;

/// The live steps of one command (CONTRACTS-17.md 3.2). Each event holds
/// the whole list. A change of a state goes out at once; a new detail of
/// the running step at most once per `COMMAND_STEPS_EVERY`, and the latest
/// one at the end of each period. Nothing goes out after the event with
/// `done`.
#[derive(Clone)]
pub(crate) struct Steps {
    shared: Arc<Mutex<Shared>>,
}

struct Shared {
    message: pb::CommandSteps,
    /// When each step started.
    started: Vec<Option<Instant>>,
    /// The paths of the host that a detail never shows, longest first, and
    /// the text in their place.
    hidden: Vec<(String, String)>,
    send: SendSteps,
    /// When the last event went out.
    sent: Instant,
    /// A detail changed after it.
    dirty: bool,
    /// A task sends the latest detail at the end of the period.
    planned: bool,
}

impl Steps {
    /// The steps `ids` of the command `command_id`, the first one RUNNING,
    /// and its event. A detail shows `home` as `~`.
    pub(crate) fn begin(command_id: &str, ids: &[&str], home: &Path, send: SendSteps) -> Steps {
        let now = Instant::now();
        let state = |at: usize| {
            if at == 0 {
                StartStepState::Running
            } else {
                StartStepState::Pending
            }
        };
        let mut shared = Shared {
            message: pb::CommandSteps {
                command_id: command_id.to_string(),
                steps: ids
                    .iter()
                    .enumerate()
                    .map(|(at, id)| pb::CommandStep {
                        id: id.to_string(),
                        state: state(at) as i32,
                        detail: String::new(),
                        duration_ms: None,
                    })
                    .collect(),
                done: false,
            },
            started: (0..ids.len()).map(|at| (at == 0).then_some(now)).collect(),
            hidden: Vec::new(),
            send,
            sent: now,
            dirty: false,
            planned: false,
        };
        shared.hide(home, "~");
        shared.emit();
        Steps {
            shared: Arc::new(Mutex::new(shared)),
        }
    }

    /// A path of the host that a detail shows as `shown`.
    pub(crate) fn hide(&self, path: &Path, shown: &str) {
        self.with(|shared| shared.hide(path, shown));
    }

    /// The running step is DONE and the next one RUNNING, in one event.
    pub(crate) fn next(&self) {
        self.with(|shared| {
            let Some(at) = shared.running() else { return };
            shared.finish(at, StartStepState::Done);
            if let Some(step) = shared.message.steps.get_mut(at + 1) {
                step.state = StartStepState::Running as i32;
                shared.started[at + 1] = Some(Instant::now());
            }
            shared.emit();
        });
    }

    /// A line of the step `id` while it runs: its detail. A line that
    /// comes when that step no longer runs changes nothing.
    pub(crate) fn progress(&self, id: &str, line: &str) {
        let plan = self.with(|shared| {
            let at = shared.running().filter(|at| shared.message.steps[*at].id == id)?;
            let detail = shared.shown(line);
            if detail.is_empty() || detail == shared.message.steps[at].detail {
                return None;
            }
            shared.message.steps[at].detail = detail;
            if shared.sent.elapsed() >= COMMAND_STEPS_EVERY {
                shared.emit();
                return None;
            }
            shared.dirty = true;
            if shared.planned {
                return None;
            }
            shared.planned = true;
            Some(shared.sent + COMMAND_STEPS_EVERY)
        });
        if let Some(Some(due)) = plan {
            self.send_at(due);
        }
    }

    /// Sends the latest detail at `due`, the end of the period, unless an
    /// event went out in between: then at the end of the new period.
    fn send_at(&self, mut due: Instant) {
        let steps = self.clone();
        tokio::spawn(async move {
            loop {
                tokio::time::sleep_until(due.into()).await;
                let again = steps.with(|shared| {
                    if !shared.dirty || shared.message.done {
                        shared.planned = false;
                        return None;
                    }
                    let end = shared.sent + COMMAND_STEPS_EVERY;
                    if Instant::now() < end {
                        return Some(end);
                    }
                    shared.planned = false;
                    shared.emit();
                    None
                });
                match again {
                    Some(Some(end)) => due = end,
                    _ => break,
                }
            }
        });
    }

    /// The end of the command, its last event (`done`): the running step
    /// is DONE, or FAILED with the text of the error as its detail.
    pub(crate) fn end<T>(&self, result: &Result<T, EngineError>) {
        self.with(|shared| {
            if shared.message.done {
                return;
            }
            if let Some(at) = shared.running() {
                match result {
                    Ok(_) => shared.finish(at, StartStepState::Done),
                    Err(error) => {
                        shared.message.steps[at].detail = shared.shown(&error.message);
                        shared.finish(at, StartStepState::Failed);
                    }
                }
            }
            shared.message.done = true;
            shared.emit();
        });
    }

    fn with<R>(&self, change: impl FnOnce(&mut Shared) -> R) -> Option<R> {
        match self.shared.lock() {
            Ok(mut shared) => Some(change(&mut shared)),
            Err(error) => {
                tracing::warn!(%error, "the steps of a command were not sent");
                None
            }
        }
    }
}

impl Shared {
    fn running(&self) -> Option<usize> {
        if self.message.done {
            return None;
        }
        self.message
            .steps
            .iter()
            .position(|step| step.state == StartStepState::Running as i32)
    }

    fn finish(&mut self, at: usize, state: StartStepState) {
        let took = self.started[at].map_or(0, |started| u64::try_from(started.elapsed().as_millis()).unwrap_or(u64::MAX));
        let step = &mut self.message.steps[at];
        step.state = state as i32;
        step.duration_ms = Some(took);
    }

    /// Sends the list as it is. The lock is held, so two events never
    /// pass each other.
    fn emit(&mut self) {
        (self.send)(self.message.clone());
        self.sent = Instant::now();
        self.dirty = false;
    }

    fn hide(&mut self, path: &Path, shown: &str) {
        let text = path.to_string_lossy().trim_end_matches('/').to_string();
        if text.is_empty() || self.hidden.iter().any(|(known, _)| *known == text) {
            return;
        }
        self.hidden.push((text, shown.to_string()));
        self.hidden.sort_by_key(|(known, _)| std::cmp::Reverse(known.len()));
    }

    /// `text` as one line of a detail: its lines joined by a space, with
    /// no credentials in a URL, each hidden path in its short form, cut to
    /// `COMMAND_STEP_DETAIL_MAX_BYTES` at a character boundary.
    fn shown(&self, text: &str) -> String {
        let joined = text
            .split(['\r', '\n'])
            .map(str::trim)
            .filter(|part| !part.is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        let mut line = without_userinfo(&joined);
        for (path, shown) in &self.hidden {
            line = replace_path(&line, path, shown);
        }
        line.truncate(line.floor_char_boundary(COMMAND_STEP_DETAIL_MAX_BYTES));
        line
    }
}

/// `text` with each `path` in it written as `shown`, where the path ends
/// there: `/Users/ana` in `/Users/ana/Code` or `'/Users/ana'`, never in
/// `/Users/anabel`.
fn replace_path(text: &str, path: &str, shown: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find(path) {
        let after = &rest[at + path.len()..];
        let ends = after
            .chars()
            .next()
            .is_none_or(|c| !(c.is_alphanumeric() || matches!(c, '.' | '_' | '-')));
        out.push_str(&rest[..at]);
        out.push_str(if ends { shown } else { path });
        rest = after;
    }
    out.push_str(rest);
    out
}

/// `text` with the credentials of each URL taken out:
/// `https://ana:secret@github.com/x` is `https://github.com/x`.
fn without_userinfo(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find("://") {
        let (head, tail) = rest.split_at(at + 3);
        out.push_str(head);
        let end = tail
            .find(|c: char| c == '/' || c.is_whitespace() || matches!(c, '\'' | '"' | '<' | '>' | '(' | ')'))
            .unwrap_or(tail.len());
        rest = match tail[..end].rfind('@') {
            Some(user_end) => &tail[user_end + 1..],
            None => tail,
        };
    }
    out.push_str(rest);
    out
}

/// True for a line of git's progress, which is no cause of a failure:
/// `Receiving objects:  42% (1204/2866)`, `remote: Counting objects: 3,
/// done.`, `remote: Total 3 (delta 0), …`. Its title starts with a capital,
/// and a number comes after the colon; git's own words (`fatal:`,
/// `error:`) are in lower case.
fn is_progress(line: &str) -> bool {
    let line = line.trim();
    let line = line.strip_prefix("remote:").map_or(line, str::trim_start);
    if line.starts_with("Total ") {
        return true;
    }
    let Some((title, rest)) = line.split_once(':') else {
        return false;
    };
    title.starts_with(|c: char| c.is_ascii_uppercase())
        && title.chars().all(|c| c.is_ascii_alphabetic() || c == ' ')
        && rest.trim_start().starts_with(|c: char| c.is_ascii_digit())
}

/// What git said that can be a cause, for the error of a clone: of each
/// line the last part after a `\r` (git's progress rewrites its line), no
/// line of progress, and no credentials in a URL. So the `fatal:` line is
/// among the last lines of the error and in the detail of the step.
fn what_git_said(text: &str) -> String {
    let lines: Vec<&str> = text
        .split('\n')
        .map(|line| line.rsplit('\r').find(|part| !part.trim().is_empty()).unwrap_or(""))
        .filter(|line| !is_progress(line))
        .collect();
    without_userinfo(&lines.join("\n"))
}

/// True when `part` is one part of a repository name by the rule of 3.1:
/// 1 to 100 characters of `[A-Za-z0-9._-]`, not `.` or `..`, not starting
/// with `-`. An empty owner is fine for `list_repos` and checked elsewhere.
pub(crate) fn part_ok(part: &str) -> bool {
    let len = part.chars().count();
    if len == 0 || len > 100 {
        return false;
    }
    if part == "." || part == ".." || part.starts_with('-') {
        return false;
    }
    part.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-'))
}

/// The rule of 3.1 for a repository `owner/name`. `INVALID_ARGUMENT` when it
/// breaks. The caller gets the name (the part after the `/`).
fn check_repo(repo: &str) -> Result<&str, EngineError> {
    let mut parts = repo.split('/');
    let (Some(owner), Some(name), None) = (parts.next(), parts.next(), parts.next()) else {
        return Err(EngineError::invalid(format!(
            "the repository {repo:?} is not exactly two parts with one /"
        )));
    };
    if !part_ok(owner) || !part_ok(name) {
        return Err(EngineError::invalid(format!(
            "the repository {repo:?} has a part that breaks the rule of 3.1"
        )));
    }
    Ok(name)
}

/// The repositories that the login can clone:
/// `gh repo list [owner] --limit <REPO_LIST_MAX> --json nameWithOwner,description,isPrivate`,
/// in the order of `gh`. `owner` is left out when it is empty (the user of
/// the login). Else it must be one part of a repository name by the rule of
/// 3.1: `INVALID_ARGUMENT` when it is not. `is_project` gets "owner/name"
/// and says if a project of this host has that repository.
pub async fn list_repos(
    tools: &Tools,
    login_env: &crate::git::Env,
    cwd: &Path,
    owner: &str,
    is_project: &(dyn Fn(&str) -> bool + Sync),
) -> Result<Vec<pb::Repo>, EngineError> {
    if !owner.is_empty() && !part_ok(owner) {
        return Err(EngineError::invalid(format!(
            "the owner {owner:?} is not one part of a repository name"
        )));
    }
    let limit = REPO_LIST_MAX.to_string();
    let mut args = vec!["repo", "list"];
    if !owner.is_empty() {
        args.push(owner);
    }
    args.push("--limit");
    args.push(limit.as_str());
    args.push("--json");
    args.push("nameWithOwner,description,isPrivate");
    let outcome = run(&tools.gh, &args, cwd, login_env, TOOL_TIMEOUT).await?.ok("gh repo list")?;
    repos_of(&outcome.stdout, is_project)
}

/// The `Vec<Repo>` of the JSON answer of `gh repo list`. `TOOL_FAILED` with a
/// short reason when it does not parse. A missing `description` is empty.
fn repos_of(stdout: &str, is_project: &dyn Fn(&str) -> bool) -> Result<Vec<pb::Repo>, EngineError> {
    let value: serde_json::Value = serde_json::from_str(stdout)
        .map_err(|error| EngineError::new(ErrorCode::ToolFailed, format!("gh repo list gave no JSON: {error}")))?;
    let items = value
        .as_array()
        .ok_or_else(|| EngineError::new(ErrorCode::ToolFailed, "gh repo list gave JSON that is not a list"))?;
    let mut repos = Vec::with_capacity(items.len());
    for item in items {
        let object = item
            .as_object()
            .ok_or_else(|| EngineError::new(ErrorCode::ToolFailed, "an entry of gh repo list is not an object"))?;
        let name_with_owner = object
            .get("nameWithOwner")
            .and_then(|field| field.as_str())
            .ok_or_else(|| EngineError::new(ErrorCode::ToolFailed, "an entry of gh repo list has no nameWithOwner"))?
            .to_string();
        let description = object
            .get("description")
            .and_then(|field| field.as_str())
            .unwrap_or_default()
            .to_string();
        let private = object.get("isPrivate").and_then(|field| field.as_bool()).unwrap_or(false);
        let is_project = is_project(&name_with_owner);
        repos.push(pb::Repo {
            name_with_owner,
            description,
            private,
            is_project,
        });
    }
    Ok(repos)
}

/// Clones `repo` ("owner/name") into `<projects_folder>/<name>` and
/// registers it with `crate::add_open::open_project`. In this order:
///
/// 1. `INVALID_ARGUMENT` for a repo that breaks the rule of 3.1.
/// 2. The organization exists (`NOT_FOUND`), and
///    `crate::add_open::check_main_folder` allows the target folder. So a
///    clone of half an hour never lands in a place that is then refused.
/// 3. The projects folder is made when it is missing. Then the target
///    folder is made with ONE call that fails when something is there
///    (`std::fs::create_dir`): `ALREADY_EXISTS`, and nothing is touched. Two
///    clones of the same repository at the same time: one of them gets
///    `ALREADY_EXISTS` here, and it never removes the folder of the other.
/// 4. `gh repo clone <repo> <folder>` with `login_env` and `CLONE_TIMEOUT`.
/// 5. `open_project`.
/// 6. When step 4 or 5 fails: the folder that step 3 made is removed, and
///    the error is passed on (`TOOL_FAILED` for the clone).
pub async fn clone_project(
    context: &AddContext,
    login_env: &crate::git::Env,
    repo: &str,
    projects_folder: &Path,
    organization_id: &str,
) -> Result<ProjectRow, EngineError> {
    clone_with_steps(context, login_env, repo, projects_folder, organization_id, None).await
}

/// `clone_project`, and with `steps` (`CLONE_STEPS`, begun by the caller
/// with `check` RUNNING) its steps go on (CONTRACTS-17.md 3.2): `clone`
/// runs from step 4 on, as `gh repo clone <repo> <folder> -- --progress`
/// with the last line of git's stderr as its detail, and `open` from step
/// 5 on. The caller ends the steps with its result. A detail shows the
/// target folder by its name and the projects folder by its name.
pub(crate) async fn clone_with_steps(
    context: &AddContext,
    login_env: &crate::git::Env,
    repo: &str,
    projects_folder: &Path,
    organization_id: &str,
    steps: Option<&Steps>,
) -> Result<ProjectRow, EngineError> {
    // 1. The repository text.
    let name = check_repo(repo)?;
    let target = projects_folder.join(name);
    if let Some(steps) = steps {
        steps.hide(&target, name);
        let projects_name = projects_folder.file_name().map(|n| n.to_string_lossy().into_owned());
        steps.hide(projects_folder, projects_name.as_deref().unwrap_or("the projects folder"));
    }

    // 2. The organization, then the rules of a main folder: before the disk
    // is touched and before `gh` runs.
    {
        let guard = context
            .store
            .lock()
            .map_err(|_| EngineError::new(ErrorCode::Internal, "the store lock is poisoned"))?;
        if organization_id.is_empty() {
            guard.first_organization_id().map_err(EngineError::from)?;
        } else if guard.organization(organization_id).map_err(EngineError::from)?.is_none() {
            return Err(EngineError::not_found(format!("no organization {organization_id}")));
        }
    }
    crate::add_open::check_main_folder(context, &target)?;

    // 3. The projects folder, then the target with ONE call.
    std::fs::create_dir_all(projects_folder).map_err(|error| EngineError::internal("make the projects folder", error))?;
    std::fs::create_dir(&target).map_err(|error| {
        if error.kind() == std::io::ErrorKind::AlreadyExists {
            EngineError::new(ErrorCode::AlreadyExists, format!("the folder {} already exists", target.display()))
        } else {
            EngineError::internal("make the folder of the clone", error)
        }
    })?;

    // 4. `gh repo clone <repo> <folder>` in the projects folder.
    let folder_text = target.to_string_lossy().into_owned();
    let mut args = vec!["repo", "clone", repo, folder_text.as_str()];
    let ran = match steps {
        None => run(&context.tools.gh, &args, projects_folder, login_env, CLONE_TIMEOUT).await,
        Some(steps) => {
            if let Ok(resolved) = tokio::fs::canonicalize(&target).await {
                steps.hide(&resolved, name);
            }
            steps.next();
            // git writes its progress into a pipe only when it is asked to.
            args.extend(["--", "--progress"]);
            let lines = steps.clone();
            run_with_lines(
                &context.tools.gh,
                &args,
                projects_folder,
                login_env,
                CLONE_TIMEOUT,
                Box::new(move |line| lines.progress(CLONE_STEPS[1], line)),
            )
            .await
            .map(|mut ran| {
                ran.stdout = what_git_said(&ran.stdout);
                ran.stderr = what_git_said(&ran.stderr);
                ran
            })
        }
    };
    if let Err(error) = ran.and_then(|ran| ran.ok("gh repo clone")) {
        remove_target(&target);
        return Err(error);
    }

    // A clone that ended with status 0 must have left a git repository.
    if std::fs::symlink_metadata(target.join(".git")).is_err() {
        remove_target(&target);
        return Err(EngineError::new(
            ErrorCode::ToolFailed,
            format!("gh repo clone {repo} left no git repository in {}", target.display()),
        ));
    }

    // 5. Register the project.
    if let Some(steps) = steps {
        steps.next();
    }
    match crate::add_open::open_project(context, &target, organization_id, login_env).await {
        Ok(row) => Ok(row),
        Err(error) => {
            remove_target(&target);
            Err(error)
        }
    }
}

/// Removes the target folder that step 3 made. A failure is logged with its
/// cause, because the caller already has the real error in hand.
fn remove_target(target: &Path) {
    if let Err(error) = std::fs::remove_dir_all(target) {
        tracing::warn!(%error, folder = %target.display(), "the folder of a failed clone could not be removed");
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};

    use bastion_store::Store;

    use super::*;

    fn git_program() -> PathBuf {
        ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
            .iter()
            .map(PathBuf::from)
            .find(|path| path.is_file())
            .expect("git is installed")
    }

    fn login_env() -> Vec<(String, String)> {
        vec![("GH_CONFIG_DIR".to_string(), "/tmp/bastion-e27".to_string())]
    }

    /// A shell script in the place of `gh`.
    fn fake_tools(folder: &Path, gh_script: &str) -> Tools {
        let gh = folder.join("fake-gh");
        std::fs::write(&gh, format!("#!/bin/sh\n{gh_script}\n")).expect("script");
        std::fs::set_permissions(&gh, std::fs::Permissions::from_mode(0o755)).expect("mode");
        Tools { git: git_program(), gh }
    }

    /// A store in memory, a root, a home folder and a projects folder under
    /// one temp folder.
    fn world(gh_script: &str) -> (tempfile::TempDir, PathBuf, AddContext, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let root = top.join("root");
        let home = top.join("home");
        for folder in [&root, &home] {
            std::fs::create_dir_all(folder).expect("folder");
        }
        let projects = home.join("Code");
        let store = Store::open_in_memory(1_000).expect("store");
        let context = AddContext {
            store: Arc::new(Mutex::new(store)),
            tools: fake_tools(&top, gh_script),
            root,
            home,
            documents_synced: false,
            desktop_synced: false,
            now_ms: 5_000,
        };
        (dir, top, context, projects)
    }

    #[tokio::test]
    async fn e27_a_repository_with_no_description_key_gets_an_empty_description() {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let tools = fake_tools(&top, r#"echo '[{"nameWithOwner":"acme/alpha","isPrivate":true}]'"#);
        let repos = list_repos(&tools, &login_env(), &top, "", &|_| false).await.expect("list");
        assert_eq!(repos.len(), 1);
        assert_eq!(repos[0].name_with_owner, "acme/alpha");
        assert_eq!(repos[0].description, "");
        assert!(repos[0].private);
        assert!(!repos[0].is_project);
    }

    #[tokio::test]
    async fn e27_a_clone_that_leaves_an_empty_folder_is_an_error_and_the_folder_goes() {
        let (_dir, _top, context, projects) = world("exit 0");
        let error = clone_project(&context, &login_env(), "acme/alpha", &projects, "")
            .await
            .expect_err("an empty clone");
        assert_eq!(error.code, ErrorCode::ToolFailed);
        assert!(!projects.join("alpha").exists(), "the empty folder is removed");
        assert!(context.store.lock().expect("lock").projects().expect("list").is_empty());
    }

    type Sent = Arc<Mutex<Vec<(Instant, pb::CommandSteps)>>>;

    /// Steps of a clone whose events are kept with the time each went out.
    fn recorded(home: &str) -> (Steps, Sent) {
        let sent: Sent = Arc::default();
        let into = sent.clone();
        let send: SendSteps = Arc::new(move |steps| into.lock().expect("lock").push((Instant::now(), steps)));
        (Steps::begin("c-1", &CLONE_STEPS, Path::new(home), send), sent)
    }

    fn states(steps: &pb::CommandSteps) -> Vec<StartStepState> {
        steps.steps.iter().map(|step| step.state()).collect()
    }

    /// CONTRACTS-17.md 3.2 rule 2: a burst of progress goes out at most once
    /// per period, the latest line at the end of it, and nothing after the
    /// last event.
    #[tokio::test]
    async fn e1703_progress_goes_out_once_per_period_and_the_latest_at_its_end() {
        use StartStepState::{Done, Pending, Running};
        let (steps, sent) = recorded("/Users/ana");
        steps.next();
        let fed = Instant::now();
        for at in 0..100 {
            steps.progress(CLONE_STEPS[1], &format!("Receiving objects: {at}%"));
            // A line of another step, or of no step, changes nothing.
            steps.progress(CLONE_STEPS[0], "not now");
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
        let fed = fed.elapsed();
        tokio::time::sleep(COMMAND_STEPS_EVERY * 2).await;
        let events = sent.lock().expect("lock").clone();
        assert_eq!(states(&events[0].1), [Running, Pending, Pending]);
        assert!(events[1..].iter().all(|(_, e)| states(e) == [Done, Running, Pending] && !e.done));
        for pair in events[1..].windows(2) {
            assert!(
                pair[1].0 - pair[0].0 >= COMMAND_STEPS_EVERY,
                "two events {:?} apart",
                pair[1].0 - pair[0].0
            );
        }
        let progress = events.len() - 2;
        assert!(progress >= 2, "{progress} progress events");
        assert!(
            progress as u128 <= fed.as_millis() / COMMAND_STEPS_EVERY.as_millis() + 2,
            "{progress} progress events in {fed:?}"
        );
        let last = &events[events.len() - 1].1;
        assert_eq!(last.steps[1].detail, "Receiving objects: 99%", "the latest line went out");
        assert!(last.steps[0].detail.is_empty());

        steps.end(&Ok::<(), EngineError>(()));
        steps.progress(CLONE_STEPS[1], "too late");
        steps.next();
        tokio::time::sleep(COMMAND_STEPS_EVERY * 2).await;
        let after = sent.lock().expect("lock").clone();
        assert_eq!(after.len(), events.len() + 1, "one last event, then nothing");
        let end = &after[after.len() - 1].1;
        assert!(end.done);
        assert_eq!(states(end), [Done, Done, Pending], "the running step ended");
        assert!(end.steps[1].duration_ms.is_some() && end.steps[2].duration_ms.is_none());
    }

    /// CONTRACTS-17.md 3.2 rules 3 and 4: a failed step holds the text of the
    /// error as one line, with no path of the host, cut at a character.
    #[tokio::test]
    async fn e1703_a_failed_step_holds_its_cause_as_one_line_with_no_path_of_the_host() {
        use StartStepState::{Failed, Pending};
        let (steps, sent) = recorded("/Users/ana");
        steps.hide(Path::new("/Users/ana/Code/alpha"), "alpha");
        steps.hide(Path::new("/Users/ana/Code"), "Code");
        steps.end(&Err::<(), _>(EngineError::new(
            ErrorCode::ToolFailed,
            "gh repo clone failed with status 128: Cloning into '/Users/ana/Code/alpha'...\r\nfatal: no /Users/anabel/x, /Users/ana/.ssh/y or /Users/ana/Code/",
        )));
        let events = sent.lock().expect("lock").clone();
        assert_eq!(events.len(), 2);
        let end = &events[1].1;
        assert!(end.done);
        assert_eq!(states(end), [Failed, Pending, Pending]);
        assert_eq!(
            end.steps[0].detail,
            "gh repo clone failed with status 128: Cloning into 'alpha'... fatal: no /Users/anabel/x, ~/.ssh/y or Code/"
        );
        assert!(end.steps[0].duration_ms.is_some());
        assert!(
            end.steps[1..]
                .iter()
                .all(|step| step.duration_ms.is_none() && step.detail.is_empty())
        );

        // 199 bytes: the 200th is in the middle of an "é".
        let (steps, sent) = recorded("/Users/ana");
        let long = format!("x{}", "é".repeat(150));
        steps.end(&Err::<(), _>(EngineError::new(ErrorCode::ToolFailed, long.clone())));
        let detail = sent.lock().expect("lock")[1].1.steps[0].detail.clone();
        assert_eq!(detail.len(), 199);
        assert!(long.starts_with(&detail));
    }

    /// Review of E1703: the progress that `--progress` adds never pushes
    /// git's cause out of the error or out of the detail.
    #[test]
    fn e1703_the_error_of_a_clone_keeps_the_cause_and_no_progress() {
        let stderr = "Cloning into 'a'...\nremote: Enumerating objects: 2866, done.\nremote: Counting objects:   1% (1/100)\rremote: Counting objects: 100% (100/100), done.\nremote: Total 2866 (delta 0), reused 0 (delta 0), pack-reused 0\nReceiving objects:  1% (1/2866)\rReceiving objects: 42% (1204/2866)\r\nResolving deltas: 100% (3/3), done.\nUpdating files: 100% (3/3), done.\nerror: RPC failed; curl 56\nfatal: early EOF\n";
        assert_eq!(
            what_git_said(stderr),
            "Cloning into 'a'...\nerror: RPC failed; curl 56\nfatal: early EOF\n"
        );
        assert_eq!(what_git_said("plain\ntext"), "plain\ntext");
        assert_eq!(
            what_git_said("GraphQL: Could not resolve to a Repository with the name 'acme/x'."),
            "GraphQL: Could not resolve to a Repository with the name 'acme/x'."
        );
        // The error of `ok` takes its last five lines: the cause is there.
        let ran = crate::tools::ToolRun {
            status: Some(128),
            stdout: String::new(),
            stderr: what_git_said(&format!("{}fatal: early EOF\n", "Receiving objects: 9% (9/99)\n".repeat(50))),
        };
        let error = ran.ok("gh repo clone").expect_err("status 128");
        assert_eq!(error.message, "gh repo clone failed with status 128: fatal: early EOF");
    }

    /// Review of E1703: no credentials of a URL in a detail or an error.
    #[test]
    fn e1703_the_credentials_of_a_url_never_reach_a_detail_or_an_error() {
        assert_eq!(
            without_userinfo("fatal: unable to access 'https://ana:ghp_secret@github.com/acme/a.git/': 403"),
            "fatal: unable to access 'https://github.com/acme/a.git/': 403"
        );
        assert_eq!(
            without_userinfo("x https://ghp_token@github.com y ssh://git@host:22/a and https://github.com/a@b"),
            "x https://github.com y ssh://host:22/a and https://github.com/a@b"
        );
        assert_eq!(what_git_said("from https://u:p@h/x\n"), "from https://h/x\n");
        let (steps, sent) = recorded("/Users/ana");
        steps.hide(Path::new("/opt/bastion"), "the engine folder");
        steps.end(&Err::<(), _>(EngineError::new(
            ErrorCode::Internal,
            "https://x-access-token:ghs_abc@github.com/a in /opt/bastion/state/gh",
        )));
        assert_eq!(
            sent.lock().expect("lock")[1].1.steps[0].detail,
            "https://github.com/a in the engine folder/state/gh"
        );
    }

    #[tokio::test]
    async fn e27_a_projects_folder_that_is_a_file_is_an_error_and_removes_nothing() {
        let (_dir, top, context, _projects) = world("exit 0");
        let file = top.join("a-file");
        std::fs::write(&file, "not a folder").expect("write");
        let error = clone_project(&context, &login_env(), "acme/alpha", &file, "")
            .await
            .expect_err("a file");
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(file.is_file(), "nothing is removed");
    }
}
