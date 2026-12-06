//! A whole engine for the acceptance tests of part 6: a real registry, a
//! real store and the real `git`, with a script in the place of `gh`. As
//! the `World` of `e31_engine.rs`.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_core::Paths;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::WorkspaceState;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{ProjectRow, SharedStore, Store};
use bastion_term::registry::{Registry, RegistryOptions, Upper};
use bastion_work::engine::{Engine, EngineOptions, restart_place};

use super::{git, repo, with_origin, write};

pub const PATIENCE: Duration = Duration::from_secs(60);

pub struct EngineWorld {
    _dir: tempfile::TempDir,
    pub top: PathBuf,
    pub store: SharedStore,
    pub engine: Engine,
    pub registry: Registry,
    gh_script: String,
    /// The engine's git is the stand-in of `super::stand_in_git`.
    stand_in_git: bool,
}

impl EngineWorld {
    /// An engine on a new root. `gh_script` is the body of the script that
    /// stands for `gh`.
    pub async fn new(gh_script: &str) -> EngineWorld {
        EngineWorld::new_with(gh_script, false).await
    }

    /// `new`; with `stand_in_git`, the engine's git is the stand-in of
    /// `super::stand_in_git` (card E66c: a listing that waits), in the
    /// folder `git-bin` of `top`.
    pub async fn new_with(gh_script: &str, stand_in_git: bool) -> EngineWorld {
        let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
        let top = std::fs::canonicalize(dir.path())
            .expect("resolve")
            .join(format!("r{}", new_id().replace('-', "")));
        for folder in ["root/state", "home/Code"] {
            std::fs::create_dir_all(top.join(folder)).expect("folder");
        }
        let store: SharedStore = Arc::new(Mutex::new(
            Store::open(&Paths::new(top.join("root")).store(), 1_000).expect("store"),
        ));
        let (engine, registry) = EngineWorld::start(&top, &store, gh_script, stand_in_git).await;
        EngineWorld {
            _dir: dir,
            top,
            store,
            engine,
            registry,
            gh_script: gh_script.to_string(),
            stand_in_git,
        }
    }

    /// An engine on the root. A second call is a restart.
    async fn start(top: &Path, store: &SharedStore, gh_script: &str, stand_in_git: bool) -> (Engine, Registry) {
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
            tools: Ok({
                let mut tools = super::tools(top, gh_script);
                if stand_in_git {
                    tools.git = super::stand_in_git(&top.join("git-bin"), &tools.git);
                }
                tools
            }),
            home,
            documents_synced: false,
            desktop_synced: false,
        })
        .await
        .expect("the engine");
        (engine, registry)
    }

    /// A second engine on the same root and store, after the first one
    /// was stopped: with `planned`, as a deploy stops it; without, as a
    /// kill does (its agents and terminals end, and it writes nothing more).
    pub async fn restart(&mut self, planned: bool) {
        if planned {
            self.engine.stop_agents().await;
        }
        self.registry.shutdown().await;
        let (engine, registry) = EngineWorld::start(&self.top, &self.store, &self.gh_script, self.stand_in_git).await;
        self.engine = engine;
        self.registry = registry;
    }

    pub async fn run_with(&self, command_id: &str, body: Body) -> Result<Outcome, pb::Error> {
        let result = self
            .engine
            .execute(
                pb::Command {
                    command_id: command_id.to_string(),
                    body: Some(body),
                },
                true,
            )
            .await;
        match result.result.expect("a result") {
            Outcome::Error(error) => Err(error),
            outcome => Ok(outcome),
        }
    }

    pub async fn run(&self, body: Body) -> Result<Outcome, pb::Error> {
        self.run_with(&new_id(), body).await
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

    /// The main folder of the project `name`.
    pub fn main(&self, name: &str) -> PathBuf {
        self.top.join("home/Code").join(name)
    }

    /// The bare repository that is the origin of the project `name`.
    pub fn origin(&self, name: &str) -> PathBuf {
        self.top.join(format!("{name}.git"))
    }

    /// A git project in `home/Code/<name>` with a bare origin beside it,
    /// opened in the engine. `.env*` and `*.log` are ignored, `.env` is a
    /// file of the copy list, and `project_file` is its `bastion.json`
    /// (empty: none).
    pub async fn project(&self, name: &str, project_file: &str) -> pb::Project {
        let main = self.main(name);
        repo(&main);
        write(&main.join(".gitignore"), ".env*\n*.log\n");
        write(&main.join(".env"), "SECRET=1\n");
        if !project_file.is_empty() {
            write(&main.join("bastion.json"), project_file);
        }
        git(&main, &["add", "."]);
        git(&main, &["commit", "-q", "-m", "settings"]);
        with_origin(&main, &self.origin(name));
        self.open(&main).await
    }

    /// Opens a folder of `home/Code` as a project.
    pub async fn open(&self, main: &Path) -> pb::Project {
        let token = self.token(main).await;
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

    /// A new workspace of a git project, waited for until it is `READY`.
    pub async fn workspace(&self, project_id: &str) -> pb::Workspace {
        let created = match self
            .run(Body::CreateWorkspace(pb::CreateWorkspace {
                project_id: project_id.to_string(),
                ..Default::default()
            }))
            .await
        {
            Ok(Outcome::Workspace(workspace)) => workspace,
            other => panic!("create_workspace: {other:?}"),
        };
        let deadline = std::time::Instant::now() + PATIENCE;
        loop {
            let workspace = self.stored_workspace(&created.workspace_id);
            if workspace.state != WorkspaceState::Creating as i32 {
                assert_eq!(workspace.state, WorkspaceState::Ready as i32, "{workspace:?}");
                return workspace;
            }
            assert!(std::time::Instant::now() < deadline, "the workspace never settled: {workspace:?}");
            tokio::time::sleep(Duration::from_millis(30)).await;
        }
    }

    /// The one workspace of a project of kind `FOLDER`.
    pub fn only_workspace(&self, project_id: &str) -> pb::Workspace {
        let mut all = self.store.lock().expect("lock").workspaces_of(project_id).expect("read");
        assert_eq!(all.len(), 1, "{all:?}");
        all.remove(0)
    }

    pub fn stored_workspace(&self, workspace_id: &str) -> pb::Workspace {
        self.store
            .lock()
            .expect("lock")
            .workspace(workspace_id)
            .expect("read")
            .expect("the workspace")
    }

    /// Puts a workspace into another state, as a later command would.
    pub fn set_state(&self, workspace_id: &str, state: WorkspaceState) {
        let mut workspace = self.stored_workspace(workspace_id);
        workspace.state = state as i32;
        self.store.lock().expect("lock").update_workspace(&workspace).expect("update");
    }

    pub fn row(&self, project_id: &str) -> ProjectRow {
        self.store
            .lock()
            .expect("lock")
            .project(project_id)
            .expect("read")
            .expect("the project")
    }

    /// The worktree of a workspace of a git project.
    pub fn folder(&self, workspace_id: &str) -> PathBuf {
        self.top.join("root/w").join(workspace_id)
    }

    /// The files of `state/tmp`: a command leaves none.
    pub fn tmp_files(&self) -> Vec<String> {
        match std::fs::read_dir(self.top.join("root/state/tmp")) {
            Ok(entries) => entries
                .map(|entry| entry.expect("entry").file_name().to_string_lossy().into_owned())
                .collect(),
            Err(_) => Vec::new(),
        }
    }
}
