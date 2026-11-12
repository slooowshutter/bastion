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
    /// The chats of this host.
    Chat {
        #[command(subcommand)]
        command: ChatCommand,
    },
    /// The checkpoints of a workspace.
    Checkpoint {
        #[command(subcommand)]
        command: CheckpointCommand,
    },
}

#[derive(Subcommand)]
enum ChatCommand {
    /// Lists the chats: ID, state, prompts that wait, approvals that wait, workspace, title.
    List,
    /// Makes a chat in a workspace and prints its ID.
    New {
        workspace: String,
        /// Default: the model of the agent.
        #[arg(long)]
        model: Option<String>,
        /// Default: the first claude account of the organization, else "a".
        #[arg(long)]
        account: Option<String>,
    },
    /// Sends a prompt and prints its ID.
    Send { chat: String, text: String },
    /// Prints the stored events: number, kind, text.
    Read {
        chat: String,
        /// Stay until the turn that runs ends.
        #[arg(long)]
        follow: bool,
    },
    /// Allows one tool use that waits. `chat read` shows the request ID.
    Allow { chat: String, request: String },
    /// Denies one tool use that waits. The message is for the agent.
    Deny {
        chat: String,
        request: String,
        message: Option<String>,
    },
    /// Interrupts the turn that runs.
    Interrupt { chat: String },
    /// Stops the agent process of a chat. Its queue stays.
    Stop { chat: String },
    /// Prints the records that the engine has no rule for. Needs no running engine.
    Raw { chat: String },
    /// Removes the usage rows of a chat and makes them again from its journal.
    RebuildUsage { chat: String },
}

#[derive(Subcommand)]
enum CheckpointCommand {
    /// Lists the checkpoints of a workspace, the newest first: number, kind, branch, turn.
    List { workspace: String },
    /// Puts the files of a workspace back to a checkpoint. Prints the number that holds the state before.
    Restore { workspace: String, n: u32 },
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
        Command::Chat { command } => chat(&paths, command).await,
        Command::Checkpoint { command } => checkpoint(&paths, command).await,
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
    checks.extend(doctor::run_checks_part3(paths).await);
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
            let state = tool::git_state(&mut client, &find(&id)?, fetched).await?;
            println!(
                "{}  behind {}  ahead {}  {}",
                state.branch, state.behind, state.ahead, state.fetch_error
            );
        }
    }
    client.close().await;
    Ok(())
}

/// The chat of the store whose ID starts with `start`, for the commands
/// that read the files of the root with no engine.
fn stored_chat(store: &pitwall_store::Store, start: &str) -> Result<String, String> {
    let chats = store.chats().map_err(|error| error.to_string())?;
    tool::pick(&chats, |chat| &chat.chat_id, start, "chat").map(|chat| chat.chat_id.clone())
}

async fn chat(paths: &Paths, command: ChatCommand) -> Result<(), String> {
    use pb::command::Body;
    use pb::command_result::Result as Outcome;
    // Two commands read the files of the root: the journal is the only
    // place that holds a record, and the usage rows are made from it.
    match &command {
        ChatCommand::Raw { chat } => {
            let store = pitwall_store::Store::open_read_only(&paths.store()).map_err(|error| error.to_string())?;
            let chat_id = stored_chat(&store, chat)?;
            for record in pitwall_work::chats::raw_records(paths, &chat_id).map_err(|error| error.message)? {
                println!(
                    "{:>6}  {}  {}:{}  {}",
                    record.seq,
                    record.native_type,
                    record.segment,
                    record.offset,
                    String::from_utf8_lossy(&record.payload)
                );
            }
            return Ok(());
        }
        ChatCommand::RebuildUsage { chat } => {
            // `open` makes a store that is missing: this command must not.
            if !paths.store().exists() {
                return Err(format!("no store at {}", paths.store().display()));
            }
            let store = pitwall_store::Store::open(&paths.store(), 0).map_err(|error| error.to_string())?;
            let chat_id = stored_chat(&store, chat)?;
            let events = pitwall_work::chats::rebuild_usage(&store, paths, &chat_id).map_err(|error| error.message)?;
            println!("the usage rows of {chat_id} were made again from {events} events");
            return Ok(());
        }
        _ => {}
    }
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    let snapshot = tool::host_snapshot(&mut client).await?;
    let find = |start: &str| tool::pick(&snapshot.chats, |c| &c.chat_id, start, "chat").map(|c| c.chat_id.clone());
    match command {
        ChatCommand::List => {
            for chat in &snapshot.chats {
                let state = chat.state().as_str_name().trim_start_matches("SESSION_STATE_").to_lowercase();
                let workspace = snapshot
                    .workspaces
                    .iter()
                    .find(|workspace| workspace.workspace_id == chat.workspace_id)
                    .map(|workspace| workspace.name.as_str())
                    .unwrap_or("-");
                println!(
                    "{}  {:<15}  {:>2} wait  {:>2} to approve  {}  {}",
                    chat.chat_id, state, chat.queued, chat.pending_approvals, workspace, chat.title
                );
            }
        }
        ChatCommand::New { workspace, model, account } => {
            let workspace = tool::pick(&snapshot.workspaces, |w| &w.workspace_id, &workspace, "workspace")?;
            let body = Body::CreateChat(pb::CreateChat {
                workspace_id: workspace.workspace_id.clone(),
                account: account.unwrap_or_default(),
                model: model.unwrap_or_default(),
                effort: String::new(),
            });
            match tool::command(&mut client, body).await? {
                Outcome::Chat(chat) => println!("{}", chat.chat_id),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
        ChatCommand::Send { chat, text } => {
            let body = Body::SendPrompt(pb::SendPrompt {
                chat_id: find(&chat)?,
                prompt_id: new_id(),
                blocks: vec![pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Text(text)),
                }],
            });
            match tool::command(&mut client, body).await? {
                Outcome::Prompt(prompt) => println!("{}", prompt.prompt_id),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
        ChatCommand::Read { chat, follow } => {
            tool::chat_read(&mut client, &find(&chat)?, follow, |event| println!("{}", tool::event_line(event))).await?;
        }
        ChatCommand::Allow { chat, request } => {
            let body = Body::AnswerApproval(pb::AnswerApproval {
                chat_id: find(&chat)?,
                request_id: request,
                decision: pb::ApprovalOption::AllowOnce as i32,
                message: String::new(),
            });
            tool::command(&mut client, body).await?;
        }
        ChatCommand::Deny { chat, request, message } => {
            let body = Body::AnswerApproval(pb::AnswerApproval {
                chat_id: find(&chat)?,
                request_id: request,
                decision: pb::ApprovalOption::Deny as i32,
                message: message.unwrap_or_default(),
            });
            tool::command(&mut client, body).await?;
        }
        ChatCommand::Interrupt { chat } => {
            let body = Body::InterruptChat(pb::InterruptChat {
                chat_id: find(&chat)?,
                cancel_queued: false,
            });
            tool::command(&mut client, body).await?;
        }
        ChatCommand::Stop { chat } => {
            tool::command(&mut client, Body::StopChat(pb::StopChat { chat_id: find(&chat)? })).await?;
        }
        ChatCommand::Raw { .. } | ChatCommand::RebuildUsage { .. } => {}
    }
    client.close().await;
    Ok(())
}

async fn checkpoint(paths: &Paths, command: CheckpointCommand) -> Result<(), String> {
    use pb::command::Body;
    use pb::command_result::Result as Outcome;
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    let snapshot = tool::host_snapshot(&mut client).await?;
    let find = |start: &str| tool::pick(&snapshot.workspaces, |w| &w.workspace_id, start, "workspace").map(|w| w.workspace_id.clone());
    let kind = |checkpoint: &pb::Checkpoint| {
        checkpoint
            .kind()
            .as_str_name()
            .trim_start_matches("CHECKPOINT_KIND_")
            .to_lowercase()
    };
    match command {
        CheckpointCommand::List { workspace } => {
            let body = Body::ListCheckpoints(pb::ListCheckpoints {
                workspace_id: find(&workspace)?,
            });
            let list = match tool::command(&mut client, body).await? {
                Outcome::Checkpoints(list) => list,
                other => return Err(format!("the engine answered {other:?}")),
            };
            for checkpoint in &list.checkpoints {
                let turn = match checkpoint.turn_id.as_str() {
                    "" => "-",
                    turn_id => turn_id,
                };
                println!(
                    "{:>4}  {:<14}  {}  {}  {} skipped",
                    checkpoint.n,
                    kind(checkpoint),
                    checkpoint.branch,
                    turn,
                    checkpoint.skipped.len()
                );
            }
        }
        CheckpointCommand::Restore { workspace, n } => {
            let body = Body::RestoreCheckpoint(pb::RestoreCheckpoint {
                workspace_id: find(&workspace)?,
                n,
                chat_id: String::new(),
            });
            match tool::command(&mut client, body).await? {
                Outcome::Checkpoint(saved) => println!("restored to {n}. The state before is checkpoint {}", saved.n),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
    }
    client.close().await;
    Ok(())
}
