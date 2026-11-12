//! Card E11 (lead). The command line of the tool `pitwall`.
//! CONTRACTS.md section 9.3. The parts behind it: `tool.rs` (lead), and
//! `frames.rs`, `doctor.rs` and `attach.rs` (card E12).

use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::PathBuf;
use std::process::ExitCode;

use clap::{Parser, Subcommand, ValueEnum};
use pitwall_cli::frames::{Direction, frame_to_json};
use pitwall_cli::{attach, doctor, tool};
use pitwall_core::Paths;
use pitwall_net::devices::{CLI_DEVICE_ID, DeviceStore};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;

#[derive(Parser)]
#[command(name = "pitwall", about = "The tool of the Pitwall engine", disable_version_flag = true)]
struct Args {
    /// The folder of the engine. Default: /opt/pitwall when it exists, else ~/.pitwall.
    #[arg(long, global = true)]
    root: Option<PathBuf>,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Runs the first checks of this host.
    Doctor,
    /// Prints frames from files, one line of JSON for each.
    Frames {
        /// The form of the output. JSON is the only one.
        #[arg(long)]
        json: bool,
        /// Who sent the frames.
        #[arg(long, value_enum)]
        from: From,
        #[arg(required = true)]
        files: Vec<PathBuf>,
    },
    /// The devices that may connect. Needs no running engine.
    Token {
        #[command(subcommand)]
        command: TokenCommand,
    },
    /// The terminals of the engine.
    Term {
        #[command(subcommand)]
        command: TermCommand,
    },
    /// The projects of this host.
    Project {
        #[command(subcommand)]
        command: ProjectCommand,
    },
    /// The workspaces of this host.
    Workspace {
        #[command(subcommand)]
        command: WorkspaceCommand,
    },
}

#[derive(Subcommand)]
enum ProjectCommand {
    /// Lists the projects: ID, kind, name.
    List,
    /// Registers a folder of this host as a project and prints its ID.
    Open { folder: PathBuf },
    /// Removes the record of a project that has no workspace. No file is touched.
    Remove { id: String },
}

#[derive(Subcommand)]
enum WorkspaceCommand {
    /// Lists the workspaces: ID, state, step, first port, name, Setup terminal, and the error of a failed one.
    List,
    /// Makes a workspace of a project and prints its ID. The steps run after that.
    Create {
        project: String,
        /// Start from this branch of origin, not from the base branch.
        #[arg(long)]
        branch: Option<String>,
    },
    /// Runs the steps of a failed workspace again.
    Retry { id: String },
    /// Removes a workspace whose creation failed.
    Discard { id: String },
    /// Replaces the copied files of a workspace by the files of the main folder.
    CopyAgain { id: String },
    /// Prints the branch of a workspace, and how far it is behind and ahead of origin.
    Git {
        id: String,
        /// Wait for the fetch that the engine starts.
        #[arg(long)]
        fetched: bool,
    },
}

#[derive(Clone, Copy, ValueEnum)]
enum From {
    Client,
    Host,
}

#[derive(Subcommand)]
enum TokenCommand {
    /// Adds a device, or gives a new token to one. Prints "device <id>" and "token <token>".
    New {
        name: String,
        /// The ID of the device. Default: a new one.
        #[arg(long)]
        device: Option<String>,
    },
    /// Refuses a device from now on.
    Revoke { device: String },
}

#[derive(Subcommand)]
enum TermCommand {
    /// Lists the terminals.
    List,
    /// Opens a terminal and prints its ID.
    Open {
        /// Default: the home folder.
        #[arg(long, default_value = "")]
        folder: String,
        /// In the folder of this workspace, with its environment.
        #[arg(long, conflicts_with = "folder")]
        workspace: Option<String>,
    },
    /// Sends the text and a line end.
    Input { id: String, text: String },
    /// Prints the text of the screen.
    Read { id: String },
    /// Stops the processes of a terminal and removes it.
    Close { id: String },
    /// A live terminal. Ctrl-] ends it.
    Attach { id: String },
}

fn main() -> ExitCode {
    let runtime = match tokio::runtime::Runtime::new() {
        Ok(runtime) => runtime,
        Err(error) => return fail(&format!("the runtime did not start: {error}")),
    };
    let code = runtime.block_on(run());
    // `term attach` reads the keyboard on a thread that waits for the next
    // key. The end of the tool must not wait for that key.
    runtime.shutdown_background();
    code
}

async fn run() -> ExitCode {
    let args = match Args::try_parse() {
        Ok(args) => args,
        Err(error) if !error.use_stderr() => error.exit(),
        Err(error) => {
            let text = error.to_string();
            let line = text.lines().next().unwrap_or_default();
            return fail(line.strip_prefix("error: ").unwrap_or(line));
        }
    };
    let paths = Paths::new(args.root.unwrap_or_else(tool::default_root));
    let result = match args.command {
        Command::Doctor => return run_doctor(&paths).await,
        Command::Frames { from, files, .. } => print_frames(from, &files),
        Command::Token { command } => token(&paths, command),
        Command::Term { command } => term(&paths, command).await,
        Command::Project { command } => project(&paths, command).await,
        Command::Workspace { command } => workspace(&paths, command).await,
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => fail(&error),
    }
}

/// An error is one line on stderr, and a status that is not 0.
fn fail(message: &str) -> ExitCode {
    eprintln!("pitwall: {}", message.replace('\n', " "));
    ExitCode::FAILURE
}

async fn run_doctor(paths: &Paths) -> ExitCode {
    let mut checks = doctor::run_checks(paths).await;
    checks.extend(doctor::run_checks_part2(paths).await);
    for check in &checks {
        println!("{:<4} {:<15} {}", if check.ok { "ok" } else { "FAIL" }, check.name, check.detail);
    }
    if checks.iter().all(|check| check.ok) {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

fn print_frames(from: From, files: &[PathBuf]) -> Result<(), String> {
    let direction = match from {
        From::Client => Direction::Client,
        From::Host => Direction::Host,
    };
    for file in files {
        let frame = std::fs::read(file).map_err(|error| format!("{}: {error}", file.display()))?;
        let line = frame_to_json(&frame, direction).map_err(|error| format!("{}: {error}", file.display()))?;
        println!("{line}");
    }
    Ok(())
}

fn token(paths: &Paths, command: TokenCommand) -> Result<(), String> {
    let state = paths.state();
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&state)
        .and_then(|()| std::fs::set_permissions(&state, std::fs::Permissions::from_mode(0o700)))
        .map_err(|error| format!("the state folder {}: {error}", state.display()))?;
    let devices = DeviceStore::open(&paths.devices_file()).map_err(|e| e.message)?;
    match command {
        TokenCommand::New { name, device } => {
            let device = device.unwrap_or_else(new_id);
            if device == CLI_DEVICE_ID {
                return Err("this is the device of the tool itself. The engine makes its token".to_string());
            }
            let token = devices.issue(&device, &name).map_err(|e| e.message)?;
            println!("device {device}");
            println!("token {token}");
        }
        TokenCommand::Revoke { device } => {
            if device == CLI_DEVICE_ID {
                return Err("the device of the tool itself cannot be revoked".to_string());
            }
            devices.revoke(&device).map_err(|e| e.message)?;
        }
    }
    Ok(())
}

async fn term(paths: &Paths, command: TermCommand) -> Result<(), String> {
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    match command {
        TermCommand::List => {
            for terminal in tool::terminals(&mut client).await? {
                let state = match pb::TerminalState::try_from(terminal.state) {
                    Ok(pb::TerminalState::Running) => "running",
                    Ok(pb::TerminalState::Exited) => "exited",
                    Ok(pb::TerminalState::Starting) => "starting",
                    _ => "unknown",
                };
                println!(
                    "{}  {:<8}  {:>3}x{:<3}  {}  {}",
                    terminal.terminal_id, state, terminal.cols, terminal.rows, terminal.folder, terminal.title
                );
            }
        }
        TermCommand::Open { folder, workspace: None } => println!("{}", tool::open(&mut client, &folder).await?.terminal_id),
        TermCommand::Open {
            workspace: Some(start), ..
        } => {
            let snapshot = tool::host_snapshot(&mut client).await?;
            let workspace = tool::pick(&snapshot.workspaces, |w| &w.workspace_id, &start, "workspace")?;
            let body = pb::command::Body::OpenTerminal(pb::OpenTerminal {
                workspace_id: workspace.workspace_id.clone(),
                ..Default::default()
            });
            match tool::command(&mut client, body).await? {
                pb::command_result::Result::Terminal(info) => println!("{}", info.terminal_id),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
        TermCommand::Input { id, text } => {
            let terminal = tool::find(&mut client, &id).await?;
            tool::input(&mut client, &terminal.terminal_id, &text).await?;
        }
        TermCommand::Read { id } => {
            let terminal = tool::find(&mut client, &id).await?;
            print!("{}", tool::read(&mut client, &terminal.terminal_id).await?);
        }
        TermCommand::Close { id } => {
            let terminal = tool::find(&mut client, &id).await?;
            tool::close(&mut client, &terminal.terminal_id).await?;
        }
        TermCommand::Attach { id } => {
            let terminal = tool::find(&mut client, &id).await?;
            return attach::attach(client, &terminal.terminal_id).await.map_err(tool::text_of);
        }
    }
    client.close().await;
    Ok(())
}

async fn project(paths: &Paths, command: ProjectCommand) -> Result<(), String> {
    use pb::command::Body;
    use pb::command_result::Result as Outcome;
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    match command {
        ProjectCommand::List => {
            for project in tool::host_snapshot(&mut client).await?.projects {
                let kind = if project.kind == pb::ProjectKind::Folder as i32 {
                    "folder"
                } else {
                    "git"
                };
                println!("{}  {:<6}  {}", project.project_id, kind, project.name);
            }
        }
        ProjectCommand::Open { folder } => {
            let folder = std::fs::canonicalize(&folder).map_err(|error| format!("{}: {error}", folder.display()))?;
            let token = tool::folder_token(&mut client, &folder).await?;
            let body = Body::OpenProject(pb::OpenProject {
                folder_token: token,
                organization_id: String::new(),
            });
            match tool::command(&mut client, body).await? {
                Outcome::Project(project) => println!("{}", project.project_id),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
        ProjectCommand::Remove { id } => {
            let snapshot = tool::host_snapshot(&mut client).await?;
            let project = tool::pick(&snapshot.projects, |p| &p.project_id, &id, "project")?;
            tool::command(
                &mut client,
                Body::RemoveProject(pb::RemoveProject {
                    project_id: project.project_id.clone(),
                }),
            )
            .await?;
        }
    }
    client.close().await;
    Ok(())
}

async fn workspace(paths: &Paths, command: WorkspaceCommand) -> Result<(), String> {
    use pb::command::Body;
    use pb::command_result::Result as Outcome;
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    let snapshot = tool::host_snapshot(&mut client).await?;
    let find = |start: &str| tool::pick(&snapshot.workspaces, |w| &w.workspace_id, start, "workspace").map(|w| w.workspace_id.clone());
    let print = |outcome: Outcome| match outcome {
        Outcome::Workspace(workspace) => {
            println!("{}", workspace.workspace_id);
            Ok(())
        }
        other => Err(format!("the engine answered {other:?}")),
    };
    match command {
        WorkspaceCommand::List => {
            for workspace in &snapshot.workspaces {
                let state = pb::WorkspaceState::try_from(workspace.state)
                    .map(|s| s.as_str_name().trim_start_matches("WORKSPACE_STATE_").to_lowercase())
                    .unwrap_or_default();
                let step = pb::WorkspaceStep::try_from(workspace.step)
                    .map(|s| s.as_str_name().trim_start_matches("WORKSPACE_STEP_").to_lowercase())
                    .unwrap_or_default();
                let error = workspace.error.as_ref().map(|e| e.message.replace('\n', " ")).unwrap_or_default();
                let setup = match workspace.setup_terminal_id.as_str() {
                    "" => "-",
                    id => id,
                };
                println!(
                    "{}  {:<8}  {:<11}  {:>5}  {}  {}  {}",
                    workspace.workspace_id, state, step, workspace.port_base, workspace.name, setup, error
                );
            }
        }
        WorkspaceCommand::Create { project, branch } => {
            let project = tool::pick(&snapshot.projects, |p| &p.project_id, &project, "project")?;
            let body = Body::CreateWorkspace(pb::CreateWorkspace {
                project_id: project.project_id.clone(),
                start: branch.map(pb::create_workspace::Start::Branch),
            });
            print(tool::command(&mut client, body).await?)?;
        }
        WorkspaceCommand::Retry { id } => {
            print(tool::command(&mut client, Body::RetryWorkspace(pb::RetryWorkspace { workspace_id: find(&id)? })).await?)?
        }
        WorkspaceCommand::Discard { id } => {
            tool::command(
                &mut client,
                Body::DiscardWorkspace(pb::DiscardWorkspace { workspace_id: find(&id)? }),
            )
            .await?;
        }
        WorkspaceCommand::CopyAgain { id } => {
            print(tool::command(&mut client, Body::CopyAgain(pb::CopyAgain { workspace_id: find(&id)? })).await?)?
        }
        WorkspaceCommand::Git { id, fetched } => {
            let id = find(&id)?;
            // A project with no origin is never fetched: nothing to wait
            // for. (An origin that is a path of the host is sent as an
            // empty text too, so it is not waited for either.)
            let has_origin = snapshot
                .workspaces
                .iter()
                .find(|workspace| workspace.workspace_id == id)
                .and_then(|workspace| snapshot.projects.iter().find(|p| p.project_id == workspace.project_id))
                .is_some_and(|project| !project.origin_url.is_empty());
            let state = tool::git_state(&mut client, &id, fetched && has_origin).await?;
            println!(
                "{}  behind {}  ahead {}  {}",
                state.branch, state.behind, state.ahead, state.fetch_error
            );
        }
    }
    client.close().await;
    Ok(())
}
