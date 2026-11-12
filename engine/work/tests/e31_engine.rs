//! Tests of card E31 (lead): the engine of part 2, with a real registry, a
//! real store and the real `git`. `gh` is a script. CONTRACTS-2.md sections
//! 3 to 7. Test 16 of ARCHITECTURE.md section 16 is the first test here, and
//! `tests/workspace/test16.sh` runs it with the real programs.

mod common;

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use common::{git, repo, with_origin, write};
use pitwall_core::Paths;
use pitwall_core::limits::{PORT_BLOCK, PORT_FIRST};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{ErrorCode, WorkspaceState, WorkspaceStep};
use pitwall_store::{SharedStore, Store};
use pitwall_term::registry::{Registry, RegistryOptions, Upper};
use pitwall_work::engine::{Engine, EngineOptions, restart_place};

const PATIENCE: Duration = Duration::from_secs(60);

struct World {
    _dir: tempfile::TempDir,
    /// A folder with a random name: the leak test looks for it.
    top: PathBuf,
    store: SharedStore,
    engine: Engine,
    registry: Registry,
}

impl World {
    async fn new() -> World {
        World::with_gh("echo 'no gh in this test' >&2; exit 1").await
    }

    async fn with_gh(gh_script: &str) -> World {
        World::build(gh_script, false).await
    }

    /// A world whose `git` writes each of its runs into `git.log`, and
    /// waits before `git <word> ...` for as long as the file `hold-<word>`
    /// is there. So a test can stop the engine in the middle of a step.
    async fn with_slow_git() -> World {
        World::build("exit 1", true).await
    }

    async fn build(gh_script: &str, slow_git: bool) -> World {
        let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path())
            .expect("resolve")
            .join(format!("r{}", new_id().replace('-', "")));
        for folder in ["root/state", "home/Code"] {
            std::fs::create_dir_all(top.join(folder)).expect("folder");
        }
        if slow_git {
            let real = common::tools(&top, "exit 1").git;
            let script = format!(
                "#!/bin/sh\necho \"$*\" >> '{top}/git.log'\nwhile [ -e '{top}/hold-'\"$1\" ]; do sleep 0.05; done\nexec '{real}' \"$@\"\n",
                top = top.display(),
                real = real.display()
            );
            write(&top.join("slow-git"), &script);
            std::fs::set_permissions(top.join("slow-git"), std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        }
        let store: SharedStore = Arc::new(Mutex::new(
            Store::open(&Paths::new(top.join("root")).store(), 1_000).expect("store"),
        ));
        let (engine, registry) = World::start(&top, &store, gh_script).await;
        World {
            _dir: dir,
            top,
            store,
            engine,
            registry,
        }
    }

    /// An engine on the root. A second call is a restart.
    async fn start(top: &Path, store: &SharedStore, gh_script: &str) -> (Engine, Registry) {
        let paths = Paths::new(top.join("root"));
        let home = top.join("home");
        let mut options = RegistryOptions::new(paths.clone());
        options.shell = vec!["/bin/sh".into()];
        options.session.step_wait = Duration::from_millis(300);
        options.store = Some(store.clone());
        options.restart_place = Some(restart_place(store.clone(), paths.clone(), home.clone()));
        let registry = Registry::load(options).await.expect("the registry");
        let engine = Engine::start(EngineOptions {
            paths,
            store: store.clone(),
            registry: registry.clone(),
            tools: Ok(match common::tools(top, gh_script) {
                tools if top.join("slow-git").is_file() => pitwall_work::tools::Tools {
                    git: top.join("slow-git"),
                    ..tools
                },
                tools => tools,
            }),
            home,
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (engine, registry)
    }

    async fn run_with(&self, command_id: &str, body: Body, local: bool) -> Result<Outcome, pb::Error> {
        let result = self
            .engine
            .execute(
                pb::Command {
                    command_id: command_id.to_string(),
                    body: Some(body),
                },
                local,
            )
            .await;
        match result.result.expect("a result") {
            Outcome::Error(error) => Err(error),
            outcome => Ok(outcome),
        }
    }

    async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        self.run_with(&new_id(), body, true).await
    }

    /// The folder token of a path, as the app finds it.
    async fn token(&self, path: &Path) -> String {
        let list = |token: String| Body::ListFolder(pb::ListFolder { folder_token: token });
        let folder = |outcome| match outcome {
            Ok(Outcome::Folder(folder)) => folder,
            other => panic!("not a folder list: {other:?}"),
        };
        let mut here: pb::FolderList = folder(self.run(list(String::new())).await);
        while !here.parent_token.is_empty() {
            here = folder(self.run(list(here.parent_token.clone())).await);
        }
        for part in path.components() {
            let std::path::Component::Normal(name) = part else { continue };
            let name = name.to_string_lossy();
            let entry = here
                .entries
                .iter()
                .find(|e| e.name == name)
                .unwrap_or_else(|| panic!("no folder {name}"))
                .clone();
            here = folder(self.run(list(entry.folder_token)).await);
        }
        here.folder_token
    }

    /// A git project in `home/Code/<name>` with an origin, opened in the engine.
    async fn project(&self, name: &str, project_file: &str) -> pb::Project {
        let main = self.top.join("home/Code").join(name);
        repo(&main);
        write(&main.join(".gitignore"), ".env*\n");
        write(&main.join(".env"), "SECRET=1\n");
        if !project_file.is_empty() {
            write(&main.join("pitwall.json"), project_file);
        }
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "settings"]);
        with_origin(&main, &self.top.join(format!("{name}.git")));
        let token = self.token(&main).await;
        match self
            .run(Body::OpenProject(pb::OpenProject {
                folder_token: token,
                organization_id: String::new(),
            }))
            .await
        {
            Ok(Outcome::Project(project)) => project,
            other => panic!("open_project: {other:?}"),
        }
    }

    async fn create(&self, project_id: &str) -> pb::Workspace {
        match self
            .run(Body::CreateWorkspace(pb::CreateWorkspace {
                project_id: project_id.to_string(),
                start: None,
            }))
            .await
        {
            Ok(Outcome::Workspace(workspace)) => workspace,
            other => panic!("create_workspace: {other:?}"),
        }
    }

    /// Saves the settings of a project as they are: the owner approves its
    /// setup command.
    async fn approve(&self, project: &pb::Project) {
        let update = Body::UpdateProject(pb::UpdateProject {
            project_id: project.project_id.clone(),
            name: project.name.clone(),
            organization_id: project.organization_id.clone(),
            settings: project.settings.clone(),
            branch_prefix: project.branch_prefix.clone(),
            approve_setup: true,
        });
        assert!(self.run(update).await.is_ok());
    }

    fn workspace(&self, id: &str) -> pb::Workspace {
        self.store
            .lock()
            .expect("lock")
            .workspace(id)
            .expect("read")
            .expect("the workspace")
    }

    /// Waits until the workspace left the state CREATING.
    async fn settled(&self, id: &str) -> pb::Workspace {
        let deadline = std::time::Instant::now() + PATIENCE;
        loop {
            let workspace = self.workspace(id);
            if workspace.state != WorkspaceState::Creating as i32 {
                return workspace;
            }
            assert!(std::time::Instant::now() < deadline, "the workspace never settled: {workspace:?}");
            tokio::time::sleep(Duration::from_millis(30)).await;
        }
    }

    fn folder(&self, id: &str) -> PathBuf {
        self.top.join("root/w").join(id)
    }

    /// How many runs of the slow git start with `start`.
    fn git_runs(&self, start: &str) -> usize {
        std::fs::read_to_string(self.top.join("git.log"))
            .unwrap_or_default()
            .lines()
            .filter(|line| line.starts_with(start))
            .count()
    }

    /// Waits until the slow git was started more than `before` times with `start`.
    async fn git_ran(&self, start: &str, before: usize) {
        let deadline = std::time::Instant::now() + PATIENCE;
        while self.git_runs(start) <= before {
            assert!(std::time::Instant::now() < deadline, "git {start} never ran");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
}

async fn wait_for_file(path: &Path) -> String {
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        if let Ok(text) = std::fs::read_to_string(path)
            && text.ends_with('\n')
        {
            return text;
        }
        assert!(std::time::Instant::now() < deadline, "{} never appeared", path.display());
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

const SETTINGS: &str = r#"{"copyList": [".env*"], "sharedFolders": ["data"], "setupCommand": "echo port=$PITWALL_PORT ws=$PITWALL_WORKSPACE base=$PITWALL_BASE_BRANCH root=$PITWALL_PROJECT_ROOT > setup.out"}"#;

/// Test 16, and the "done when" of part 2: three workspaces at the same time.
#[tokio::test(flavor = "multi_thread")]
async fn e31_three_workspaces_at_the_same_time_each_get_everything() {
    let w = World::new().await;
    let project = w.project("alpha", SETTINGS).await;
    assert_eq!(project.settings_source, pb::SettingsSource::File as i32);
    let main = w.top.join("home/Code/alpha");
    // The owner saves the settings of the project on this host: that
    // approves its setup command.
    w.approve(&project).await;
    git(&main, &["commit", "-q", "-am", "the saved settings"]);
    git(&main, &["push", "-q", "origin", "main"]);

    let (a, b, c) = tokio::join!(
        w.create(&project.project_id),
        w.create(&project.project_id),
        w.create(&project.project_id)
    );
    let mut names = Vec::new();
    let mut ports = Vec::new();
    for created in [a, b, c] {
        assert_eq!(created.state, WorkspaceState::Creating as i32, "the answer comes at once");
        let workspace = w.settled(&created.workspace_id).await;
        assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
        let folder = w.folder(&workspace.workspace_id);
        // The worktree, on a new branch with the name of the workspace, from origin/main.
        assert_eq!(git(&folder, &["branch", "--show-current"]).trim(), workspace.name);
        assert_eq!(workspace.branch, workspace.name);
        assert_eq!(workspace.start_ref, "origin/main");
        // The copy list, the link, .context.
        assert_eq!(std::fs::read_to_string(folder.join(".env")).expect("the copy"), "SECRET=1\n");
        assert_eq!(std::fs::read_link(folder.join("data")).expect("the link"), main.join("data"));
        assert!(folder.join(".context").is_dir());
        // The setup command ran in a "Setup" terminal, with the four variables.
        let said = wait_for_file(&folder.join("setup.out")).await;
        assert_eq!(
            said,
            format!(
                "port={} ws={} base=main root={}\n",
                workspace.port_base,
                workspace.name,
                main.display()
            )
        );
        assert!(w.registry.session(&workspace.setup_terminal_id).is_some());
        // Nothing of all that shows in git.
        assert_eq!(git(&folder, &["status", "--porcelain"]).trim(), "?? setup.out");
        names.push(workspace.name);
        ports.push(workspace.port_base);
    }
    names.sort();
    names.dedup();
    assert_eq!(names.len(), 3, "three names");
    ports.sort();
    assert_eq!(
        ports,
        [PORT_FIRST, PORT_FIRST + PORT_BLOCK, PORT_FIRST + 2 * PORT_BLOCK],
        "three port blocks"
    );
    // The shared folder exists one time, and the exclude file has both lines.
    assert!(main.join("data").is_dir());
    let exclude = std::fs::read_to_string(main.join(".git/info/exclude")).expect("exclude");
    assert!(exclude.contains("\n/data\n") && exclude.contains("\n.context/\n"), "{exclude}");
    assert_eq!(git(&main, &["status", "--porcelain"]).trim(), "", "the main folder stays clean");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_a_step_that_fails_is_named_and_a_retry_goes_on_from_it() {
    let w = World::new().await;
    // `README.md` is tracked: it cannot be a shared folder.
    let project = w.project("alpha", r#"{"sharedFolders": ["README.md"]}"#).await;
    let created = w.create(&project.project_id).await;
    let failed = w.settled(&created.workspace_id).await;
    assert_eq!(
        (failed.state, failed.step),
        (WorkspaceState::Failed as i32, WorkspaceStep::Shared as i32)
    );
    let error = failed.error.clone().expect("the error");
    assert_eq!(error.code, ErrorCode::FailedPrecondition as i32);
    assert!(error.message.contains("README.md"), "{}", error.message);
    // What the steps before made is kept.
    assert!(!failed.name.is_empty() && w.folder(&failed.workspace_id).join(".git").exists());
    // Only a failed workspace can be tried again, and a ready one never discarded.
    let other = w.project("beta", "").await;
    let ready = w.settled(&w.create(&other.project_id).await.workspace_id).await;
    assert_eq!(ready.state, WorkspaceState::Ready as i32);
    for body in [
        Body::RetryWorkspace(pb::RetryWorkspace {
            workspace_id: ready.workspace_id.clone(),
        }),
        Body::DiscardWorkspace(pb::DiscardWorkspace {
            workspace_id: ready.workspace_id.clone(),
        }),
    ] {
        assert_eq!(
            w.run(body).await.expect_err("not failed").code,
            ErrorCode::FailedPrecondition as i32
        );
    }

    // The owner fixes the project file, and the retry finishes with the same name.
    let main = w.top.join("home/Code/alpha");
    write(&main.join("pitwall.json"), r#"{"sharedFolders": ["data"]}"#);
    let retried = match w
        .run(Body::RetryWorkspace(pb::RetryWorkspace {
            workspace_id: failed.workspace_id.clone(),
        }))
        .await
    {
        Ok(Outcome::Workspace(workspace)) => workspace,
        other => panic!("retry: {other:?}"),
    };
    assert_eq!(retried.state, WorkspaceState::Creating as i32);
    let done = w.settled(&failed.workspace_id).await;
    assert_eq!(done.state, WorkspaceState::Ready as i32, "{done:?}");
    assert_eq!((done.name.as_str(), done.error.is_none()), (failed.name.as_str(), true));
    assert!(w.folder(&done.workspace_id).join("data").is_symlink());
    assert!(
        w.store.lock().expect("lock").open_intents().expect("intents").is_empty(),
        "every intent is closed"
    );
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_a_failed_workspace_can_be_discarded_and_its_branch_stays() {
    let w = World::new().await;
    let project = w.project("alpha", r#"{"sharedFolders": ["README.md"]}"#).await;
    let failed = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(failed.state, WorkspaceState::Failed as i32);
    let folder = w.folder(&failed.workspace_id);
    write(&folder.join("half-done.txt"), "x\n");
    assert!(matches!(
        w.run(Body::DiscardWorkspace(pb::DiscardWorkspace {
            workspace_id: failed.workspace_id.clone()
        }))
        .await,
        Ok(Outcome::Done(_))
    ));
    assert!(!folder.exists());
    let main = w.top.join("home/Code/alpha");
    assert!(
        git(&main, &["branch", "--list", &failed.branch]).contains(&failed.branch),
        "the branch stays"
    );
    assert!(!git(&main, &["worktree", "list"]).contains(&failed.workspace_id));
    assert!(
        w.store
            .lock()
            .expect("lock")
            .workspace(&failed.workspace_id)
            .expect("read")
            .is_none()
    );
    // The name is used for ever: the next workspace of that city gets a number, or another city.
    assert!(
        w.store
            .lock()
            .expect("lock")
            .name_used(&project.project_id, &failed.name)
            .expect("read")
    );
    assert_eq!(
        w.run(Body::DiscardWorkspace(pb::DiscardWorkspace {
            workspace_id: failed.workspace_id
        }))
        .await
        .expect_err("gone")
        .code,
        ErrorCode::NotFound as i32
    );
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_an_engine_that_stopped_in_a_step_leaves_a_failed_workspace_that_a_retry_finishes() {
    let w = World::new().await;
    let project = w.project("alpha", "").await;
    // A workspace as a crash in the step COPY leaves it: its row says CREATING.
    let done = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    let mut stuck = done.clone();
    stuck.state = WorkspaceState::Creating as i32;
    stuck.step = WorkspaceStep::Copy as i32;
    stuck.port_base = 0;
    {
        let store = w.store.lock().expect("lock");
        store.update_workspace(&stuck).expect("write");
        store.open_intent("create_workspace", &stuck.workspace_id, 5).expect("intent");
    }
    std::fs::remove_file(w.folder(&stuck.workspace_id).join(".env")).expect("the copy is not there yet");
    w.registry.shutdown().await;

    // The next start of the engine.
    let (engine, registry) = World::start(&w.top, &w.store, "exit 1").await;
    let failed = w.workspace(&stuck.workspace_id);
    assert_eq!(
        (failed.state, failed.step),
        (WorkspaceState::Failed as i32, WorkspaceStep::Copy as i32)
    );
    assert_eq!(
        failed.error.as_ref().map(|e| e.message.as_str()),
        Some("the engine stopped during this step")
    );
    assert!(w.store.lock().expect("lock").open_intents().expect("intents").is_empty());
    let retry = pb::Command {
        command_id: new_id(),
        body: Some(Body::RetryWorkspace(pb::RetryWorkspace {
            workspace_id: stuck.workspace_id.clone(),
        })),
    };
    assert!(matches!(engine.execute(retry, true).await.result, Some(Outcome::Workspace(_))));
    let finished = w.settled(&stuck.workspace_id).await;
    assert_eq!(finished.state, WorkspaceState::Ready as i32, "{finished:?}");
    assert!(w.folder(&stuck.workspace_id).join(".env").is_file() && finished.port_base >= PORT_FIRST);
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_a_repeated_command_id_runs_one_time() {
    let w = World::new().await;
    let project = w.project("alpha", "").await;
    let id = new_id();
    let body = || {
        Body::CreateWorkspace(pb::CreateWorkspace {
            project_id: project.project_id.clone(),
            start: None,
        })
    };
    // Two at the same moment, and one later: all three are the same answer.
    let (first, second) = tokio::join!(w.run_with(&id, body(), true), w.run_with(&id, body(), true));
    let third = w.run_with(&id, body(), true).await;
    assert_eq!(first, second);
    assert_eq!(first, third);
    assert_eq!(w.store.lock().expect("lock").workspaces().expect("list").len(), 1);
    // A list is not stored: it is asked again each time.
    assert!(matches!(
        w.run_with(&id, Body::ListFolder(pb::ListFolder::default()), true).await,
        Ok(Outcome::Folder(_))
    ));
    assert_eq!(
        w.run_with("not-an-id", body(), true).await.expect_err("a bad ID").code,
        ErrorCode::InvalidArgument as i32
    );
    let Ok(Outcome::Workspace(workspace)) = first else {
        panic!("{first:?}")
    };
    w.settled(&workspace.workspace_id).await;
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_a_plain_folder_is_a_project_with_one_workspace_and_terminals() {
    let w = World::new().await;
    let notes = w.top.join("home/notes");
    write(&notes.join("todo.txt"), "x\n");
    let token = w.token(&notes).await;
    let Ok(Outcome::Project(project)) = w
        .run(Body::OpenProject(pb::OpenProject {
            folder_token: token.clone(),
            organization_id: String::new(),
        }))
        .await
    else {
        panic!("open");
    };
    assert_eq!(
        (project.kind, project.name.as_str(), project.folder_name.as_str()),
        (pb::ProjectKind::Folder as i32, "notes", "notes")
    );
    assert_eq!(project.settings_source, pb::SettingsSource::Engine as i32);
    let workspaces = w.store.lock().expect("lock").workspaces_of(&project.project_id).expect("list");
    assert_eq!(workspaces.len(), 1);
    assert_eq!(
        w.run(Body::CreateWorkspace(pb::CreateWorkspace {
            project_id: project.project_id.clone(),
            start: None
        }))
        .await
        .expect_err("one only")
        .code,
        ErrorCode::FailedPrecondition as i32
    );

    // A terminal of that workspace starts in the folder, with its two variables.
    let Ok(Outcome::Terminal(terminal)) = w
        .run(Body::OpenTerminal(pb::OpenTerminal {
            workspace_id: workspaces[0].workspace_id.clone(),
            ..Default::default()
        }))
        .await
    else {
        panic!("open_terminal");
    };
    assert_eq!(
        (terminal.workspace_id.as_str(), terminal.folder.as_str()),
        (workspaces[0].workspace_id.as_str(), ""),
        "the folder of a workspace is never sent"
    );
    let session = w.registry.session(&terminal.terminal_id).expect("the session");
    session
        .input(
            terminal.epoch,
            b"echo ws=$PITWALL_WORKSPACE root=$PITWALL_PROJECT_ROOT port=[$PITWALL_PORT] > said.out\n",
        )
        .await
        .expect("input");
    assert_eq!(
        wait_for_file(&notes.join("said.out")).await,
        format!("ws=notes root={} port=[]\n", notes.display())
    );

    // A terminal by a folder token: its folder is kept for a new shell and never sent.
    let Ok(Outcome::Terminal(by_token)) = w
        .run(Body::OpenTerminal(pb::OpenTerminal {
            folder_token: token,
            ..Default::default()
        }))
        .await
    else {
        panic!("open_terminal with a token");
    };
    assert_eq!(by_token.folder, "");
    let rows = w.store.lock().expect("lock").terminals().expect("rows");
    let row = rows.iter().find(|row| row.terminal_id == by_token.terminal_id).expect("its row");
    assert!(row.folder_private && row.folder == notes.to_str().expect("utf-8"));
    // The rules of open_terminal.
    let two = Body::OpenTerminal(pb::OpenTerminal {
        folder: "/tmp".into(),
        folder_token: "x".into(),
        ..Default::default()
    });
    assert_eq!(w.run(two).await.expect_err("two places").code, ErrorCode::InvalidArgument as i32);
    let typed = || {
        Body::OpenTerminal(pb::OpenTerminal {
            folder: "/tmp".into(),
            ..Default::default()
        })
    };
    assert_eq!(
        w.run_with(&new_id(), typed(), false)
            .await
            .expect_err("a typed path on the network")
            .code,
        ErrorCode::InvalidArgument as i32
    );
    assert!(
        matches!(w.run_with(&new_id(), typed(), true).await, Ok(Outcome::Terminal(_))),
        "the tool on the local socket may"
    );
    assert_eq!(
        w.run(Body::OpenTerminal(pb::OpenTerminal {
            folder_token: "0".repeat(64),
            ..Default::default()
        }))
        .await
        .expect_err("an unknown token")
        .code,
        ErrorCode::NotFound as i32
    );

    // Removing the project closes the terminal of its workspace and touches no file.
    assert!(matches!(
        w.run(Body::RemoveProject(pb::RemoveProject {
            project_id: project.project_id.clone()
        }))
        .await,
        Ok(Outcome::Done(_))
    ));
    assert!(w.registry.session(&terminal.terminal_id).is_none());
    assert!(notes.join("todo.txt").is_file());
    assert!(w.store.lock().expect("lock").projects().expect("list").is_empty());
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_the_settings_of_a_project_live_in_its_file() {
    let w = World::new().await;
    let project = w.project("alpha", "").await;
    let main = w.top.join("home/Code/alpha");
    assert_eq!(project.settings_source, pb::SettingsSource::Engine as i32);
    assert!(!main.join("pitwall.json").exists());
    let update = |settings: Option<pb::ProjectSettings>, name: &str| {
        Body::UpdateProject(pb::UpdateProject {
            project_id: project.project_id.clone(),
            name: name.into(),
            organization_id: project.organization_id.clone(),
            settings,
            branch_prefix: "marc/".into(),
            approve_setup: false,
        })
    };
    // A new name alone: no file is made.
    let Ok(Outcome::Project(renamed)) = w.run(update(None, "alpha two")).await else {
        panic!("rename")
    };
    assert_eq!((renamed.name.as_str(), renamed.branch_prefix.as_str()), ("alpha two", "marc/"));
    assert!(!main.join("pitwall.json").exists(), "a rename never writes the project file");

    // With settings: the file is written, and git says that it is not committed.
    let settings = pb::ProjectSettings {
        base_branch: "main".into(),
        copy_list: vec![".env*".into()],
        shared_folders: vec!["data".into()],
        setup_command: "make".into(),
        rebuildable: vec![],
    };
    let Ok(Outcome::Project(saved)) = w.run(update(Some(settings.clone()), "alpha two")).await else {
        panic!("save")
    };
    assert_eq!(saved.settings, Some(settings.clone()));
    assert_eq!(saved.settings_source, pb::SettingsSource::FileChanged as i32);
    let file: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(main.join("pitwall.json")).expect("the file")).expect("JSON");
    assert_eq!(file["setupCommand"], "make");
    git(&main, &["add", "pitwall.json"]);
    git(&main, &["commit", "-q", "-m", "settings"]);
    // The owner edits the file by hand: the next workspace gets the new prefix and no setup.
    write(&main.join("pitwall.json"), r#"{"baseBranch": "main"}"#);
    let workspace = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
    assert_eq!(workspace.branch, format!("marc/{}", workspace.name));
    assert!(workspace.setup_terminal_id.is_empty() && !w.folder(&workspace.workspace_id).join("data").exists());

    // What is refused.
    let bad_path = pb::ProjectSettings {
        copy_list: vec!["../outside".into()],
        base_branch: "main".into(),
        ..Default::default()
    };
    assert_eq!(
        w.run(update(Some(bad_path), "alpha two")).await.expect_err("a path").code,
        ErrorCode::InvalidArgument as i32
    );
    let bad_branch = pb::ProjectSettings {
        base_branch: "--upload-pack=x".into(),
        ..Default::default()
    };
    assert_eq!(
        w.run(update(Some(bad_branch), "alpha two")).await.expect_err("a branch").code,
        ErrorCode::InvalidArgument as i32
    );
    // A broken file is never written over.
    write(&main.join("pitwall.json"), "<<<<<<< HEAD\n");
    assert_eq!(
        w.run(update(Some(settings), "alpha two")).await.expect_err("a broken file").code,
        ErrorCode::FailedPrecondition as i32
    );
    assert_eq!(std::fs::read_to_string(main.join("pitwall.json")).expect("read"), "<<<<<<< HEAD\n");
    let Ok(Outcome::Project(still)) = w.run(update(None, "alpha three")).await else {
        panic!("a rename with a broken file works")
    };
    assert_eq!(still.settings_source, pb::SettingsSource::FileBroken as i32);
    assert!(!still.settings_error.is_empty());
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_organizations_and_logins() {
    // A gh that is logged in when the folder of the login holds `hosts.yml`.
    let gh = r#"case "$1 $2" in
  "auth status") if [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then echo "  ✓ Logged in to github.com account ana-lima (keyring)"; exit 0; fi; echo "not logged in" >&2; exit 1 ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac"#;
    let w = World::with_gh(gh).await;
    let root = w.top.join("root");
    // The first organization has its git config from the start.
    let first = w.store.lock().expect("lock").first_organization().expect("first");
    let config = |id: &str| std::fs::read_to_string(root.join("state/gitconfig").join(id)).expect("the git config");
    assert!(config(&first.organization_id).starts_with("[include]"));
    assert!(!config(&first.organization_id).contains("[credential"), "no login, no helper");

    let Ok(Outcome::GitLogin(login)) = w.run(Body::CreateGitLogin(pb::CreateGitLogin { name: "personal".into() })).await else {
        panic!("create login")
    };
    assert_eq!(login.state, pb::GitLoginState::LoggedOut as i32);
    // Its terminal has GH_CONFIG_DIR, and the row remembers the login for a new shell.
    let folder = root.join("state/gh").join(&login.git_login_id);
    let session = w.registry.session(&login.terminal_id).expect("the login terminal");
    session
        .input(
            session.status().borrow().epoch,
            b"echo \"$GH_CONFIG_DIR\" > \"$GH_CONFIG_DIR/seen\"\n",
        )
        .await
        .expect("input");
    assert_eq!(wait_for_file(&folder.join("seen")).await.trim(), folder.to_str().expect("utf-8"));
    let rows = w.store.lock().expect("lock").terminals().expect("rows");
    assert!(
        rows.iter()
            .any(|row| row.terminal_id == login.terminal_id && row.git_login_id == login.git_login_id && row.name == "GitHub login")
    );
    assert_eq!(
        w.run(Body::CreateGitLogin(pb::CreateGitLogin { name: "PERSONAL".into() }))
            .await
            .expect_err("the name is taken")
            .code,
        ErrorCode::AlreadyExists as i32
    );

    // The owner "logs in", and the check sees it.
    write(&folder.join("hosts.yml"), "x\n");
    let Ok(Outcome::GitLogin(checked)) = w
        .run(Body::CheckGitLogin(pb::CheckGitLogin {
            git_login_id: login.git_login_id.clone(),
        }))
        .await
    else {
        panic!("check")
    };
    assert_eq!(
        (checked.state, checked.account.as_str()),
        (pb::GitLoginState::LoggedIn as i32, "ana-lima")
    );

    // An organization with that login and an identity.
    let work_id = new_id();
    let Ok(Outcome::Organization(mut work)) = w
        .run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: work_id.clone(),
            name: "Work".into(),
        }))
        .await
    else {
        panic!("create")
    };
    work.git_login_id = login.git_login_id.clone();
    work.git_name = "Ana Lima".into();
    work.git_email = "ana@work.example".into();
    work.accounts = vec![pb::AgentAccount {
        account_id: new_id(),
        agent: "claude".into(),
        name: "Claude a".into(),
    }];
    let Ok(Outcome::Organization(saved)) = w
        .run(Body::UpdateOrganization(pb::UpdateOrganization {
            organization: Some(work.clone()),
        }))
        .await
    else {
        panic!("update")
    };
    assert_eq!(saved.accounts, work.accounts);
    let text = config(&work_id);
    assert!(
        text.contains("name = \"Ana Lima\"") && text.contains("email = \"ana@work.example\"") && text.contains("auth git-credential"),
        "{text}"
    );
    // The first organization shares nothing with it: its file has no identity.
    assert!(!config(&first.organization_id).contains("Ana Lima"));

    // What is refused.
    assert_eq!(
        w.run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: "x".into(),
            name: "X".into()
        }))
        .await
        .expect_err("a bad ID")
        .code,
        ErrorCode::InvalidArgument as i32
    );
    assert_eq!(
        w.run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: new_id(),
            name: "work".into()
        }))
        .await
        .expect_err("the name")
        .code,
        ErrorCode::AlreadyExists as i32
    );
    let mut bad = work.clone();
    bad.git_email = "a\nb".into();
    assert_eq!(
        w.run(Body::UpdateOrganization(pb::UpdateOrganization { organization: Some(bad) }))
            .await
            .expect_err("a line end")
            .code,
        ErrorCode::InvalidArgument as i32
    );
    assert!(config(&work_id).contains("ana@work.example"), "a refused update writes nothing");

    // A project of that organization: its workspace commits with the identity of the organization.
    let project = w.project("alpha", "").await;
    let update = Body::UpdateProject(pb::UpdateProject {
        project_id: project.project_id.clone(),
        name: "alpha".into(),
        organization_id: work_id.clone(),
        settings: None,
        branch_prefix: String::new(),
        approve_setup: false,
    });
    assert!(w.run(update).await.is_ok());
    let workspace = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
    let Ok(Outcome::Terminal(terminal)) = w
        .run(Body::OpenTerminal(pb::OpenTerminal {
            workspace_id: workspace.workspace_id.clone(),
            ..Default::default()
        }))
        .await
    else {
        panic!("terminal")
    };
    let session = w.registry.session(&terminal.terminal_id).expect("session");
    session
        .input(
            terminal.epoch,
            b"(git config user.email; echo \"$GH_CONFIG_DIR\") > who.tmp; mv who.tmp who.out\n",
        )
        .await
        .expect("input");
    let said = wait_for_file(&w.folder(&workspace.workspace_id).join("who.out")).await;
    assert_eq!(said, format!("ana@work.example\n{}\n", folder.display()));
    w.registry.shutdown().await;
}

/// Found by the checker of P2.0 and by the security review of this code: a
/// `pitwall.json` that came with a clone could run a command on the host.
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_setup_command_that_the_owner_did_not_approve_is_typed_and_not_run() {
    let w = World::new().await;
    let project = w.project("alpha", r#"{"setupCommand": "echo ran > setup.out"}"#).await;
    let workspace = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
    let folder = w.folder(&workspace.workspace_id);
    let session = w
        .registry
        .session(&workspace.setup_terminal_id)
        .expect("the Setup terminal is there");
    // The command stands at the prompt, for the owner to read.
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        let snapshot = session.snapshot().await.expect("snapshot");
        if String::from_utf8_lossy(&snapshot.bytes).contains("echo ran > setup.out") {
            break;
        }
        assert!(
            std::time::Instant::now() < deadline,
            "the command never showed in the Setup terminal"
        );
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(!folder.join("setup.out").exists(), "a command that nobody approved ran");
    // The owner presses Return: now it runs.
    let epoch = session.status().borrow().epoch;
    session.input(epoch, b"\n").await.expect("the Return of the owner");
    assert_eq!(wait_for_file(&folder.join("setup.out")).await, "ran\n");

    // Saving another setting approves nothing: the next workspace waits too.
    let rename = Body::UpdateProject(pb::UpdateProject {
        project_id: project.project_id.clone(),
        name: "alpha".into(),
        organization_id: project.organization_id.clone(),
        settings: project.settings.clone(),
        branch_prefix: "x/".into(),
        approve_setup: false,
    });
    let Ok(Outcome::Project(saved)) = w.run(rename).await else {
        panic!("save")
    };
    assert!(!saved.setup_approved);
    let unapproved = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    tokio::time::sleep(Duration::from_millis(800)).await;
    assert!(
        !w.folder(&unapproved.workspace_id).join("setup.out").exists(),
        "saving another setting approved the command"
    );

    // An approval with no settings names no text: it is refused.
    let blind = Body::UpdateProject(pb::UpdateProject {
        project_id: project.project_id.clone(),
        name: "alpha".into(),
        organization_id: project.organization_id.clone(),
        settings: None,
        branch_prefix: String::new(),
        approve_setup: true,
    });
    assert_eq!(
        w.run(blind).await.expect_err("no text to approve").code,
        ErrorCode::InvalidArgument as i32
    );

    // After he approved it, the next workspace runs it by itself.
    w.approve(&project).await;
    let second = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(wait_for_file(&w.folder(&second.workspace_id).join("setup.out")).await, "ran\n");
    // A teammate changes the command in the file: it waits again.
    write(
        &w.top.join("home/Code/alpha/pitwall.json"),
        r#"{"setupCommand": "echo changed > setup.out"}"#,
    );
    let third = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(third.state, WorkspaceState::Ready as i32);
    tokio::time::sleep(Duration::from_millis(800)).await;
    assert!(
        !w.folder(&third.workspace_id).join("setup.out").exists(),
        "a changed command ran with no approval"
    );
    w.registry.shutdown().await;
}

/// CONTRACTS-2.md section 5.3: no typed field of a message from the host
/// holds an absolute path of the host.
#[tokio::test(flavor = "multi_thread")]
async fn e31_no_typed_field_of_the_host_stream_holds_a_path_of_the_host() {
    let w = World::new().await;
    let mut subscription = w.registry.subscribe_host();
    let project = w.project("alpha", SETTINGS).await;
    let workspace = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(workspace.state, WorkspaceState::Ready as i32);
    let _ = w
        .run(Body::OpenTerminal(pb::OpenTerminal {
            workspace_id: workspace.workspace_id.clone(),
            ..Default::default()
        }))
        .await;
    let token = w.token(&w.top.join("home")).await;
    let _ = w
        .run(Body::OpenTerminal(pb::OpenTerminal {
            folder_token: token,
            ..Default::default()
        }))
        .await;
    tokio::time::sleep(Duration::from_millis(300)).await;

    // The random name of the folder above everything, as a path part.
    let needle = format!("/{}", w.top.file_name().expect("name").to_string_lossy());
    let mut seen = 0;
    let mut check = |what: &str, mut text: String| {
        seen += 1;
        // Free text is excluded by name: the title of a terminal, and the
        // message of an error. They are cleared before the search.
        if let Some(at) = text.find("title: \"") {
            let end = text[at + 8..].find('"').map_or(text.len(), |e| at + 8 + e);
            text.replace_range(at + 8..end, "");
        }
        assert!(!text.contains(&needle), "{what} holds a path of the host: {text}");
    };
    let snapshot = w.registry.subscribe_host().snapshot;
    for project in &snapshot.projects {
        let mut project = project.clone();
        project.settings_error.clear();
        check("a project", format!("{project:?}"));
    }
    for workspace in &snapshot.workspaces {
        let mut workspace = workspace.clone();
        workspace.error = None;
        check("a workspace", format!("{workspace:?}"));
    }
    for terminal in &snapshot.terminals {
        check("a terminal", format!("{terminal:?}"));
    }
    for item in snapshot
        .organizations
        .iter()
        .map(|o| format!("{o:?}"))
        .chain(snapshot.git_logins.iter().map(|l| format!("{l:?}")))
    {
        check("an organization or a login", item);
    }
    while let Ok((_, event)) = subscription.events.try_recv() {
        let text = match event {
            pb::host_event::Event::WorkspaceUpserted(mut workspace) => {
                workspace.error = None;
                format!("{workspace:?}")
            }
            pb::host_event::Event::ProjectUpserted(mut project) => {
                project.settings_error.clear();
                format!("{project:?}")
            }
            other => format!("{other:?}"),
        };
        check("an event", text);
    }
    assert!(seen > 10, "only {seen} messages were looked at");
    assert!(
        snapshot.projects[0].origin_url.is_empty(),
        "an origin that is a path of the host is sent as an empty text"
    );
    w.registry.shutdown().await;
}

/// CONTRACTS-2.md section 9.
#[tokio::test(flavor = "multi_thread")]
async fn e31_the_git_stream_counts_behind_and_ahead_and_fetches_at_a_subscribe() {
    let w = World::new().await;
    let project = w.project("alpha", "").await;
    let created = w.create(&project.project_id).await;
    let workspace = w.settled(&created.workspace_id).await;
    assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
    let id = workspace.workspace_id.clone();
    let folder = w.folder(&id);

    // Another clone pushes one commit to origin.
    let other = w.top.join("other");
    git(&w.top, &["clone", "-q", w.top.join("alpha.git").to_str().expect("utf-8"), "other"]);
    write(&other.join("new.txt"), "x\n");
    git(&other, &["add", "."]);
    git(&other, &["commit", "-q", "-m", "from another clone"]);
    git(&other, &["push", "-q", "origin", "main"]);

    // The answer of the subscribe waits for no fetch.
    let mut states = w.engine.watch_git(id.clone()).await.expect("subscribe");
    let first = states.borrow_and_update().clone();
    assert_eq!(
        (first.branch.as_str(), first.behind, first.ahead, first.fetched_ms),
        (workspace.branch.as_str(), 0, 0, 0)
    );
    // The subscribe started a fetch: then the commit of origin counts.
    tokio::time::timeout(PATIENCE, states.changed())
        .await
        .expect("an event after the fetch")
        .expect("open");
    let second = states.borrow_and_update().clone();
    assert_eq!((second.behind, second.ahead, second.fetch_error.as_str()), (1, 0, ""));
    assert!(second.fetched_ms > 0);

    // A commit in the worktree counts at the next subscribe, with no new
    // fetch, and the first subscriber gets it as an event.
    write(&folder.join("mine.txt"), "x\n");
    git(&folder, &["add", "mine.txt"]);
    git(&folder, &["commit", "-q", "-m", "mine"]);
    let again = w.engine.watch_git(id.clone()).await.expect("a second subscribe");
    let third = again.borrow().clone();
    assert_eq!((third.behind, third.ahead, third.fetched_ms), (1, 1, second.fetched_ms));
    tokio::time::timeout(PATIENCE, states.changed())
        .await
        .expect("an event for the first subscriber")
        .expect("open");
    assert_eq!(*states.borrow(), third);

    // The errors of a subscribe.
    let error = w.engine.watch_git(new_id()).await.expect_err("no such workspace");
    assert_eq!(error.code, ErrorCode::NotFound);
    let notes = w.top.join("home/notes");
    write(&notes.join("todo.txt"), "x\n");
    let token = w.token(&notes).await;
    let Ok(Outcome::Project(plain)) = w
        .run(Body::OpenProject(pb::OpenProject {
            folder_token: token,
            organization_id: String::new(),
        }))
        .await
    else {
        panic!("open");
    };
    let only = w.store.lock().expect("lock").workspaces_of(&plain.project_id).expect("list");
    let error = w
        .engine
        .watch_git(only[0].workspace_id.clone())
        .await
        .expect_err("a plain folder has no git state");
    assert_eq!(error.code, ErrorCode::FailedPrecondition);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e31_a_fetch_that_fails_is_named_and_the_numbers_stay() {
    let w = World::new().await;
    let project = w.project("alpha", "").await;
    let created = w.create(&project.project_id).await;
    let workspace = w.settled(&created.workspace_id).await;
    assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
    let folder = w.folder(&workspace.workspace_id);
    write(&folder.join("mine.txt"), "x\n");
    git(&folder, &["add", "mine.txt"]);
    git(&folder, &["commit", "-q", "-m", "mine"]);
    std::fs::rename(w.top.join("alpha.git"), w.top.join("gone.git")).expect("origin goes away");

    let mut states = w.engine.watch_git(workspace.workspace_id.clone()).await.expect("subscribe");
    assert_eq!(states.borrow_and_update().ahead, 1);
    tokio::time::timeout(PATIENCE, states.changed())
        .await
        .expect("an event after the fetch")
        .expect("open");
    let state = states.borrow().clone();
    assert_eq!((state.behind, state.ahead, state.fetched_ms), (0, 1, 0));
    assert!(!state.fetch_error.is_empty(), "the error of git is in the state");
    w.registry.shutdown().await;
}

// ------------------------------------------------------------------------
// What the checker of part 2 found (12 Nov). Each test failed before its fix.

/// A command of part 2 answers `SHUTTING_DOWN` while the engine stops, as
/// the commands of part 1 do (CONTRACTS.md section 8.1).
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_command_is_refused_while_the_engine_stops() {
    let w = World::new().await;
    w.registry.shutdown().await;
    let create = Body::CreateOrganization(pb::CreateOrganization {
        organization_id: new_id(),
        name: "Late".into(),
    });
    assert_eq!(
        w.run(create).await.expect_err("the engine stops").code,
        ErrorCode::ShuttingDown as i32
    );
    assert_eq!(w.store.lock().expect("lock").organizations().expect("list").len(), 1);
}

/// A client subscribes to `host`: each project whose file changed on disk
/// gets its own event, not only the first one.
#[tokio::test(flavor = "multi_thread")]
async fn e31_each_project_whose_file_changed_gets_its_event() {
    let w = World::new().await;
    let alpha = w.project("alpha", "").await;
    let beta = w.project("beta", "").await;
    for name in ["alpha", "beta"] {
        write(
            &w.top.join("home/Code").join(name).join("pitwall.json"),
            r#"{"setupCommand": "make"}"#,
        );
    }
    let mut subscription = w.registry.subscribe_host();
    w.engine.refresh().await;
    let mut changed = Vec::new();
    while let Ok((_, event)) = subscription.events.try_recv() {
        let pb::host_event::Event::ProjectUpserted(project) = event else {
            panic!("not a project: {event:?}")
        };
        assert_eq!(project.settings.expect("settings").setup_command, "make");
        changed.push(project.project_id);
    }
    changed.sort();
    let mut both = vec![alpha.project_id, beta.project_id];
    both.sort();
    assert_eq!(changed, both, "one event for each project that changed");
    // Nothing changed since: a second subscribe sends no event.
    w.engine.refresh().await;
    assert!(subscription.events.try_recv().is_err());
    w.registry.shutdown().await;
}

/// The refresh of a subscribe runs `git status` for each project. What a
/// command publishes in that time stays in the snapshot.
#[tokio::test(flavor = "multi_thread")]
async fn e31_what_is_published_during_a_refresh_is_not_lost() {
    let w = World::with_slow_git().await;
    let alpha = w.project("alpha", r#"{"setupCommand": "make"}"#).await;
    let before = w.git_runs("status");
    write(&w.top.join("hold-status"), "");
    let refresh = tokio::spawn(w.engine.refresh());
    w.git_ran("status", before).await;
    // The refresh waits for git now. An organization is made, and the
    // project gets a new name.
    let made = Body::CreateOrganization(pb::CreateOrganization {
        organization_id: new_id(),
        name: "Work".into(),
    });
    assert!(w.run(made).await.is_ok());
    std::fs::remove_file(w.top.join("hold-status")).expect("let git go on");
    let rename = Body::UpdateProject(pb::UpdateProject {
        project_id: alpha.project_id.clone(),
        name: "alpha two".into(),
        organization_id: alpha.organization_id.clone(),
        settings: None,
        branch_prefix: String::new(),
        approve_setup: false,
    });
    assert!(w.run(rename).await.is_ok());
    refresh.await.expect("the refresh");
    let snapshot = w.registry.subscribe_host().snapshot;
    assert!(
        snapshot.organizations.iter().any(|o| o.name == "Work"),
        "the refresh put its old list over the new organization"
    );
    assert_eq!(snapshot.projects[0].name, "alpha two");
    w.registry.shutdown().await;
}

/// The owner takes his approval back: he saves the settings with the tick
/// off. The next workspace types the command and does not enter it.
#[tokio::test(flavor = "multi_thread")]
async fn e31_an_approval_is_taken_back_by_a_save_with_the_tick_off() {
    let w = World::new().await;
    let project = w.project("alpha", r#"{"setupCommand": "echo ran > setup.out"}"#).await;
    w.approve(&project).await;
    let first = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(wait_for_file(&w.folder(&first.workspace_id).join("setup.out")).await, "ran\n");

    let untick = Body::UpdateProject(pb::UpdateProject {
        project_id: project.project_id.clone(),
        name: project.name.clone(),
        organization_id: project.organization_id.clone(),
        settings: project.settings.clone(),
        branch_prefix: project.branch_prefix.clone(),
        approve_setup: false,
    });
    let Ok(Outcome::Project(saved)) = w.run(untick).await else {
        panic!("save")
    };
    assert!(!saved.setup_approved, "the tick is off, so the approval is gone");
    let second = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(second.state, WorkspaceState::Ready as i32, "{second:?}");
    let session = w.registry.session(&second.setup_terminal_id).expect("the Setup terminal");
    let deadline = std::time::Instant::now() + PATIENCE;
    while !String::from_utf8_lossy(&session.snapshot().await.expect("snapshot").bytes).contains("echo ran > setup.out") {
        assert!(
            std::time::Instant::now() < deadline,
            "the command never showed in the Setup terminal"
        );
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(
        !w.folder(&second.workspace_id).join("setup.out").exists(),
        "the command ran after the approval was taken back"
    );
    w.registry.shutdown().await;
}

/// CONTRACTS-2.md section 6: a fetch of the `git:` stream waits in the
/// line of its project, behind a workspace that is in its step WORKTREE.
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_fetch_of_the_git_stream_waits_in_the_line_of_its_project() {
    let w = World::with_slow_git().await;
    let project = w.project("alpha", "").await;
    let ready = w.settled(&w.create(&project.project_id).await.workspace_id).await;
    assert_eq!(ready.state, WorkspaceState::Ready as i32, "{ready:?}");
    // A second workspace stands in `git worktree add`: it holds the line.
    let before = w.git_runs("worktree add");
    write(&w.top.join("hold-worktree"), "");
    let held = w.create(&project.project_id).await;
    w.git_ran("worktree add", before).await;
    // The fetch of a workspace has no ref after `origin`.
    let stream_fetches = || {
        std::fs::read_to_string(w.top.join("git.log"))
            .expect("the log")
            .lines()
            .filter(|line| *line == "fetch origin")
            .count()
    };
    let mut states = w.engine.watch_git(ready.workspace_id.clone()).await.expect("subscribe");
    assert_eq!(states.borrow_and_update().fetched_ms, 0);
    tokio::time::sleep(Duration::from_millis(700)).await;
    assert_eq!(stream_fetches(), 0, "the fetch ran while a workspace held the line");
    // The line is free: now the fetch runs.
    std::fs::remove_file(w.top.join("hold-worktree")).expect("let git go on");
    tokio::time::timeout(PATIENCE, states.changed())
        .await
        .expect("an event after the fetch")
        .expect("open");
    assert_eq!(stream_fetches(), 1);
    assert!(states.borrow().fetched_ms > 0);
    assert_eq!(w.settled(&held.workspace_id).await.state, WorkspaceState::Ready as i32);
    w.registry.shutdown().await;
}

/// `update_project` checks everything that can refuse it before it writes
/// `pitwall.json`.
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_refused_update_writes_no_project_file() {
    let w = World::new().await;
    w.project("alpha", "").await;
    let beta = w.project("beta", "").await;
    let file = w.top.join("home/Code/beta/pitwall.json");
    let taken = Body::UpdateProject(pb::UpdateProject {
        project_id: beta.project_id.clone(),
        // Without the case of the letters, as the store compares.
        name: "ALPHA".into(),
        organization_id: beta.organization_id.clone(),
        settings: Some(pb::ProjectSettings {
            base_branch: "main".into(),
            setup_command: "make".into(),
            ..Default::default()
        }),
        branch_prefix: String::new(),
        approve_setup: true,
    });
    assert_eq!(
        w.run(taken).await.expect_err("the name is taken").code,
        ErrorCode::AlreadyExists as i32
    );
    assert!(!file.exists(), "a refused update wrote the project file");
    // Its own name, in another case, is no refusal.
    let own = Body::UpdateProject(pb::UpdateProject {
        project_id: beta.project_id.clone(),
        name: "Beta".into(),
        organization_id: beta.organization_id.clone(),
        settings: None,
        branch_prefix: String::new(),
        approve_setup: false,
    });
    assert!(w.run(own).await.is_ok());
    w.registry.shutdown().await;
}

/// CONTRACTS-2.md 6.6: an orphan is a folder of `w/`. A file there, like
/// the `.DS_Store` of the Finder, is none.
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_file_in_the_folder_of_the_workspaces_is_no_orphan() {
    let w = World::new().await;
    let paths = Paths::new(w.top.join("root"));
    write(&paths.workspaces().join(".DS_Store"), "x");
    assert_eq!(Engine::orphans_of(&w.store.lock().expect("lock"), &paths), Vec::<String>::new());
    std::fs::create_dir_all(paths.workspaces().join("left-behind")).expect("folder");
    assert_eq!(
        Engine::orphans_of(&w.store.lock().expect("lock"), &paths),
        ["the folder w/left-behind has no workspace"]
    );
    w.registry.shutdown().await;
}

/// A gh that is logged in when the folder of the login holds `hosts.yml`.
const GH_LOGIN: &str = r#"case "$1 $2" in
  "auth status") if [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then echo "  ✓ Logged in to github.com account ana-lima (keyring)"; exit 0; fi; echo "not logged in" >&2; exit 1 ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac"#;

/// CONTRACTS-2.md section 7: the engine checks a login when its terminal
/// ends. The owner types `gh auth login` there and then `exit`.
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_login_is_checked_when_its_terminal_ends() {
    let w = World::with_gh(GH_LOGIN).await;
    let Ok(Outcome::GitLogin(login)) = w.run(Body::CreateGitLogin(pb::CreateGitLogin { name: "personal".into() })).await else {
        panic!("create login")
    };
    assert_eq!(login.state, pb::GitLoginState::LoggedOut as i32);
    // The owner "logs in" and leaves the shell.
    write(&w.top.join("root/state/gh").join(&login.git_login_id).join("hosts.yml"), "x\n");
    let session = w.registry.session(&login.terminal_id).expect("the login terminal");
    session.input(session.status().borrow().epoch, b"exit\n").await.expect("input");
    let deadline = std::time::Instant::now() + Duration::from_secs(15);
    loop {
        let logins = w.registry.subscribe_host().snapshot.git_logins;
        if logins[0].state == pb::GitLoginState::LoggedIn as i32 {
            assert_eq!(logins[0].account, "ana-lima");
            break;
        }
        assert!(
            std::time::Instant::now() < deadline,
            "the login was not checked after its terminal ended"
        );
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    w.registry.shutdown().await;
}

/// A login whose terminal cannot open leaves nothing behind: no row that
/// holds its name, and no folder.
#[tokio::test(flavor = "multi_thread")]
async fn e31_a_login_whose_terminal_cannot_open_leaves_nothing_behind() {
    let w = World::with_gh(GH_LOGIN).await;
    let create = || Body::CreateGitLogin(pb::CreateGitLogin { name: "personal".into() });
    // The terminal starts in the home folder: it is away for a moment.
    std::fs::rename(w.top.join("home"), w.top.join("away")).expect("the home folder goes away");
    assert_eq!(
        w.run(create()).await.expect_err("no folder for the terminal").code,
        ErrorCode::NotFound as i32
    );
    assert!(w.store.lock().expect("lock").git_logins().expect("list").is_empty());
    let folders = std::fs::read_dir(w.top.join("root/state/gh")).map_or(0, |entries| entries.count());
    assert_eq!(folders, 0, "the folder of the login stayed");
    std::fs::rename(w.top.join("away"), w.top.join("home")).expect("the home folder is back");
    assert!(w.run(create()).await.is_ok(), "the name is free for a second try");
    w.registry.shutdown().await;
}

/// The login of the host user's own `gh` (12 Nov: the owner had `gh` logged
/// in and was stuck at "Clone" with "No login"): with `~/.config/gh` there,
/// the engine offers "gh of this host", whose folder is a link to it.
#[tokio::test(flavor = "multi_thread")]
async fn lead_the_gh_of_the_host_is_a_login_that_needs_no_new_one() {
    let gh = r#"case "$1 $2" in
  "auth status") if [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then echo "  ✓ Logged in to github.com account ana-lima (keyring)"; exit 0; fi; exit 1 ;;
  *) exit 9 ;;
esac"#;
    let w = World::with_gh(gh).await;
    let own = w.top.join("home/.config/gh");
    std::fs::create_dir_all(&own).expect("the gh folder of the host user");
    std::fs::write(own.join("hosts.yml"), "github.com:\n").expect("hosts.yml");
    // A start finds it.
    w.registry.shutdown().await;
    let (engine, _registry) = World::start(&w.top, &w.store, gh).await;
    let login = w
        .store
        .lock()
        .expect("lock")
        .git_login(pitwall_work::engine::HOST_LOGIN_ID)
        .expect("store")
        .expect("the login of the host");
    assert_eq!(login.name, pitwall_work::engine::HOST_LOGIN_NAME);
    let link = w.top.join("root/state/gh").join(pitwall_work::engine::HOST_LOGIN_ID);
    assert_eq!(std::fs::read_link(&link).expect("a link"), own);
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::CheckGitLogin(pb::CheckGitLogin {
            git_login_id: login.git_login_id.clone(),
        })),
    };
    let Some(Outcome::GitLogin(checked)) = engine.execute(command, true).await.result else {
        panic!("check")
    };
    assert_eq!(checked.state, pb::GitLoginState::LoggedIn as i32);
    assert_eq!(checked.account, "ana-lima");
}
