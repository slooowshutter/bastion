//! Card E11 (lead). The command line of the tool `bastion`.
//! CONTRACTS.md section 9.3. The parts behind it: `tool.rs` (lead), and
//! `frames.rs`, `doctor.rs` and `attach.rs` (card E12).

use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::PathBuf;
use std::process::ExitCode;

use bastion_cli::frames::{Direction, frame_to_json};
use bastion_cli::{attach, doctor, pair, tool, voice};
use bastion_core::Paths;
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use clap::{Parser, Subcommand, ValueEnum};

#[derive(Parser)]
#[command(name = "bastion", about = "The tool of the Bastion engine", disable_version_flag = true)]
struct Args {
    /// The folder of the engine. Default: /opt/bastion when it exists, else ~/.bastion.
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
    /// Adds a phone: makes a one-time code, and answers the device that asks with it.
    Pair {
        #[command(subcommand)]
        command: PairCommand,
    },
    /// The key of Apple, for the pushes to a paired phone.
    Push {
        #[command(subcommand)]
        command: PushCommand,
    },
    /// The ElevenLabs key and agent of the voice agent of the phone.
    Voice {
        #[command(subcommand)]
        command: VoiceCommand,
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
    /// Opens a port of a workspace of a host on 127.0.0.1 of this machine, as the app does. Prints "localhost:<port>" and stays
    Forward {
        /// The full ID of the workspace.
        workspace: String,
        /// The port on the host.
        port: u16,
        /// The engine of the host: <tailnet address or name>:<port>.
        #[arg(long)]
        host: String,
        /// The ID of a device of that host (`bastion token new` there).
        #[arg(long)]
        device: String,
        /// A file whose first line is the token of the device. A token is never an argument.
        #[arg(long)]
        token_file: PathBuf,
        /// The local port. Default: the same number, or the next free one above it.
        #[arg(long)]
        listen: Option<u16>,
    },
    /// The newest sample of each limit window of each account. Needs no running engine
    Limits,
    /// The last starts of the chats of this host, the slowest first: chat, start time, total, slowest step, MCP counts
    Starts {
        /// How many of the newest starts.
        #[arg(long, default_value_t = 20)]
        last: u32,
    },
    /// The tool hub for an agent: carries JSON-RPC lines between stdin, stdout and the engine
    Mcp {
        #[arg(long)]
        chat: String,
    },
    /// Installs the newest release of GitHub on this host when it is newer, once no chat runs a turn (part 24). The
    /// engine of a host runs it by itself every 10 minutes; its lines are in state/update.log
    Update {
        /// Also on a build of a dev Mac, also a version that failed before, and with no wait for the chats.
        #[arg(long)]
        now: bool,
    },
    /// Another machine, over SSH: its checks, the install of Bastion there, the way back, its removal. One JSON line
    /// for each check or step. With --root, the root on that machine (a test option)
    Machine {
        #[command(subcommand)]
        command: MachineCommand,
    },
}

#[derive(Subcommand)]
enum MachineCommand {
    /// Checks a machine over SSH and prints one JSON line for each check. Changes nothing.
    Probe {
        /// A name of ~/.ssh/config, host or user@host.
        ssh_name: String,
        /// The machine runs Bastion already: fewer checks are required.
        #[arg(long)]
        update: bool,
        #[command(flatten)]
        test: MachineTestOptions,
    },
    /// Installs Bastion on a machine over SSH, or updates it. One JSON line for each step.
    Install {
        ssh_name: String,
        /// The machine runs Bastion already: fewer checks are required.
        #[arg(long)]
        update: bool,
        /// Makes a device token there for this name and prints it as the line "credential".
        #[arg(long)]
        device_name: Option<String>,
        /// Does not wait for the turns of chats that run there.
        #[arg(long)]
        now: bool,
        /// The programs to install: <folder>/<os>-<arch>/bastiond and bastion.
        #[arg(long)]
        programs: Option<PathBuf>,
        #[command(flatten)]
        test: MachineTestOptions,
    },
    /// Stops and removes the services of Bastion on a machine. The root stays.
    Remove {
        ssh_name: String,
        #[command(flatten)]
        test: MachineTestOptions,
    },
    /// Puts back the engine that the last update of a machine replaced, and starts it. One JSON line
    /// for the step.
    Back {
        ssh_name: String,
        /// Does not wait for the turns of chats that run there.
        #[arg(long)]
        now: bool,
        #[command(flatten)]
        test: MachineTestOptions,
    },
}

/// The test options of `bastion machine` (CONTRACTS-8.md 4.1 rule 7), given
/// together with the global --root, or not at all.
#[derive(clap::Args)]
struct MachineTestOptions {
    /// The port of the test engine (a test option).
    #[arg(long)]
    port: Option<u16>,
    /// The suffix of the labels of the test engine, 1 to 16 of [a-z0-9] (a test option).
    #[arg(long)]
    label_suffix: Option<String>,
    /// An ssh config file for ssh and scp (a test option).
    #[arg(long)]
    ssh_config: Option<PathBuf>,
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
        /// The ID of an entry of the agent registry, for example "codex" or "antigravity". Default: "claude".
        #[arg(long)]
        agent: Option<String>,
    },
    /// Sends a prompt and prints its ID.
    Send {
        chat: String,
        text: String,
        /// A file to attach. It goes to .context/attachments/ of the workspace first. Can be given more than once.
        #[arg(long)]
        attach: Vec<PathBuf>,
        /// While a turn runs, the prompt goes into that turn and the agent reads it at its next step; else it waits in the queue (CONTRACTS-3.md section 18).
        #[arg(long)]
        steer: bool,
    },
    /// Sets the model of a chat. "" is the default of the agent.
    Model { chat: String, model: String },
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
    /// Prints the records that the engine has no rule for, each with its time. Needs no running engine.
    Raw { chat: String },
    /// Prints the starts of a chat, oldest first: start time, each step's seconds, total, MCP counts, outcome.
    Timings { chat: String },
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
    /// Prints the ports of a workspace as the engine saw them at its last look: port, address, process ID, command.
    Ports { id: String },
    /// Prints the branch of a workspace, and how far it is behind and ahead of origin.
    Git {
        id: String,
        /// Wait for the fetch that the engine starts.
        #[arg(long)]
        fetched: bool,
    },
    /// Archives a workspace: its agents and terminals stop, its work is kept, its folder goes. Prints
    /// what an archive would not keep by itself (why, bytes, path), then the ID. Each such entry is
    /// kept with the archive unless an option names it.
    Archive {
        id: String,
        /// Only print what would not be kept, the chats that run and the terminals that live. Archive nothing.
        #[arg(long)]
        preview: bool,
        /// Delete this entry with the folder. Can be given more than once.
        #[arg(long, value_name = "PATH")]
        delete: Vec<String>,
        /// Move the folder of this entry to the main folder, as a shared folder. Can be given more than once.
        #[arg(long, value_name = "PATH")]
        share: Vec<String>,
    },
    /// Brings an archived workspace back: its folder, its work as it was (not staged), its kept files.
    Restore { id: String },
    /// Removes an archived workspace for good: its record, its chats, its checkpoints, its kept files.
    /// The branch stays. The name of the workspace must be typed.
    Delete { id: String, name: String },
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
    /// Prints each device: ID, name, token or key, kind, date of pairing, revoked.
    List,
}

#[derive(Subcommand)]
enum PairCommand {
    /// Makes a one-time code for a phone, in place of the one before. Prints the link and the code.
    New,
    /// Prints the code that lives and the device that asks with it.
    List,
    /// Allows the device that asks. The device ID, or its first 8 characters.
    Allow { device: String },
    /// Denies the device that asks. The device ID, or its first 8 characters.
    Deny { device: String },
    /// Ends the code that lives.
    End,
}

#[derive(Subcommand)]
enum PushCommand {
    /// Gives the engine the key of Apple from its file AuthKey_<KEY_ID>.p8: push is on.
    Key {
        /// The .p8 file that Apple gave.
        file: PathBuf,
        /// The team ID of the developer account, 10 characters.
        #[arg(long)]
        team: String,
        /// The key ID, 10 characters. Default: the one in the name of the file.
        #[arg(long)]
        key_id: Option<String>,
    },
    /// Removes the key of Apple: push is off.
    Off,
}

#[derive(Subcommand)]
enum VoiceCommand {
    /// Gives the engine the ElevenLabs API key, read from stdin, and the agent: voice is on.
    Key {
        /// The ID of the ElevenLabs agent that the phone talks to.
        #[arg(long)]
        agent: String,
    },
    /// Removes the ElevenLabs key: voice is off. Refused once a key is set (an
    /// agent can run this tool): then delete state/voice.json on the host.
    Off,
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
    // A reader that closed the pipe (`| head`, `| grep -q`) ends the tool
    // quietly, as it ends any Unix tool, not with a panic message.
    let default_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let text = info.payload().downcast_ref::<String>().map(String::as_str).unwrap_or_default();
        if text.starts_with("failed printing to stdout") && text.contains("Broken pipe") {
            std::process::exit(141);
        }
        default_hook(info);
    }));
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
    let paths = Paths::new(args.root.clone().unwrap_or_else(tool::default_root));
    let result = match args.command {
        Command::Doctor => return run_doctor(&paths).await,
        // The tool on the client Mac (CONTRACTS-8.md 4.1): `--root` names the
        // root on the machine, not one of this Mac.
        Command::Machine { command } => return machine(args.root, command).await,
        Command::Update { now } => {
            let args = bastion_cli::update::UpdateArgs { now };
            bastion_cli::update::update(&paths, args, &mut std::io::stderr()).await
        }
        Command::Frames { from, files, .. } => print_frames(from, &files),
        Command::Token { command } => token(&paths, command),
        Command::Pair { command } => pair_command(&paths, command).await,
        Command::Push { command } => push_command(&paths, command).await,
        Command::Voice { command } => voice_command(&paths, command).await,
        Command::Term { command } => term(&paths, command).await,
        Command::Project { command } => project(&paths, command).await,
        Command::Workspace { command } => workspace(&paths, command).await,
        Command::Chat { command } => chat(&paths, command).await,
        Command::Checkpoint { command } => checkpoint(&paths, command).await,
        Command::Forward {
            workspace,
            port,
            host,
            device,
            token_file,
            listen,
        } => forward(workspace, port, host, device, &token_file, listen).await,
        Command::Limits => limits(&paths),
        Command::Starts { last } => starts(&paths, last).await,
        Command::Mcp { chat } => mcp(&paths, &chat).await,
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => fail(&error),
    }
}

/// `bastion machine` (CONTRACTS-8.md sections 4 and 5): `machine.rs` (card
/// E801b) and `machine_install.rs` (card E803a) print the lines and give the
/// status.
async fn machine(root: Option<PathBuf>, command: MachineCommand) -> ExitCode {
    use bastion_cli::machine_install::InstallArgs;
    use bastion_cli::machine_ssh::MachineArgs;
    let machine_args = |ssh_name: String, test: MachineTestOptions| MachineArgs {
        ssh_name,
        root,
        port: test.port,
        label_suffix: test.label_suffix,
        ssh_config: test.ssh_config,
    };
    match command {
        MachineCommand::Probe { ssh_name, update, test } => bastion_cli::machine::probe(&machine_args(ssh_name, test), update).await,
        MachineCommand::Install {
            ssh_name,
            update,
            device_name,
            now,
            programs,
            test,
        } => {
            let args = InstallArgs {
                machine: machine_args(ssh_name, test),
                update,
                device_name,
                now,
                programs,
            };
            bastion_cli::machine_install::install(&args).await
        }
        MachineCommand::Remove { ssh_name, test } => bastion_cli::machine_install::remove(&machine_args(ssh_name, test)).await,
        MachineCommand::Back { ssh_name, now, test } => bastion_cli::machine_install::back(&machine_args(ssh_name, test), now).await,
    }
}

/// CONTRACTS-3.md 16.1. The agent reads stdout: nothing else goes there.
async fn mcp(paths: &Paths, chat: &str) -> Result<(), String> {
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    let input = tokio::io::BufReader::new(tokio::io::stdin());
    bastion_cli::mcp::run(&mut client, chat, input, tokio::io::stdout()).await
}

/// CONTRACTS-3.md 17.4: account, agent, window, percent, reset, age.
/// The client side of a forward (CONTRACTS-6.md 11.2, point 1): listens on
/// `127.0.0.1`, on the same port number or the next free one above it, and
/// carries each connection to the host. It ends only with an error.
async fn forward(
    workspace_id: String,
    port: u16,
    host: String,
    device_id: String,
    token_file: &std::path::Path,
    listen: Option<u16>,
) -> Result<(), String> {
    let token = std::fs::read_to_string(token_file)
        .map_err(|error| format!("the token file {}: {error}", token_file.display()))?
        .lines()
        .next()
        .unwrap_or_default()
        .trim()
        .to_string();
    let mut listener = None;
    for local in listen.unwrap_or(port)..=u16::MAX {
        match tokio::net::TcpListener::bind(("127.0.0.1", local)).await {
            Ok(bound) => {
                listener = Some((bound, local));
                break;
            }
            // A port that the owner named is taken as it is, or not at all.
            Err(error) if listen.is_some() => return Err(format!("the local port {local}: {error}")),
            Err(_) => {}
        }
    }
    let (listener, local) = listener.ok_or(format!("no local port is free from {port} up"))?;
    println!("localhost:{local}");
    let to = bastion_net::fwd::ForwardTo {
        host,
        workspace_id,
        port,
        device_id,
        token,
    };
    Err(format!(
        "the local port {local}: {}",
        bastion_net::fwd::serve_client(listener, to).await
    ))
}

fn limits(paths: &Paths) -> Result<(), String> {
    let store = bastion_store::Store::open_read_only(&paths.store()).map_err(|error| error.to_string())?;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or_default();
    for row in store.latest_limits().map_err(|error| error.to_string())? {
        let percent = row
            .used_percent
            .map(|used| format!("{used:.0}%"))
            .unwrap_or_else(|| "?".to_string());
        let resets = row
            .resets_at_ms
            .map(|at| match at.checked_sub(now) {
                Some(left) => format!("resets in {}", minutes(left)),
                None => "reset since".to_string(),
            })
            .unwrap_or_default();
        println!(
            "{:<4} {:<7} {:<28} {:>5}  {:<20} {} ago, {}",
            row.account,
            row.agent,
            row.window,
            percent,
            resets,
            minutes(now.saturating_sub(row.ts_ms)),
            row.source
        );
    }
    Ok(())
}

/// "3 h 5 min", "12 min", "0 min".
fn minutes(ms: u64) -> String {
    let total = ms / 60_000;
    match (total / 60, total % 60) {
        (0, m) => format!("{m} min"),
        (h, m) => format!("{h} h {m} min"),
    }
}

/// An error is one line on stderr, and a status that is not 0.
fn fail(message: &str) -> ExitCode {
    eprintln!("bastion: {}", message.replace('\n', " "));
    ExitCode::FAILURE
}

async fn run_doctor(paths: &Paths) -> ExitCode {
    let mut checks = doctor::run_checks(paths).await;
    checks.extend(doctor::run_checks_part2(paths).await);
    checks.extend(doctor::run_checks_part3(paths).await);
    let home = std::env::var_os("HOME")
        .filter(|home| !home.is_empty())
        .map_or_else(|| PathBuf::from("/"), PathBuf::from);
    checks.extend(doctor::run_checks_part5(paths, &home).await);
    checks.push(doctor::check_host_key(paths));
    checks.extend(doctor::run_checks_part8(paths).await);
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
        TokenCommand::List => {
            for line in pair::token_list(paths)? {
                println!("{line}");
            }
        }
    }
    Ok(())
}

/// `bastion pair` (CONTRACTS-7.md 4.5), on the local socket.
async fn pair_command(paths: &Paths, command: PairCommand) -> Result<(), String> {
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    match command {
        PairCommand::New => {
            for line in pair::pair_new(&mut client).await? {
                println!("{line}");
            }
        }
        PairCommand::List => println!("{}", pair::pair_list(&mut client).await?),
        PairCommand::Allow { device } => pair::pair_allow(&mut client, &device).await?,
        PairCommand::Deny { device } => pair::pair_deny(&mut client, &device).await?,
        PairCommand::End => pair::pair_end(&mut client).await?,
    }
    Ok(())
}

/// `bastion push` (CONTRACTS-7.md 7.5, 8.2), on the local socket.
async fn push_command(paths: &Paths, command: PushCommand) -> Result<(), String> {
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    match command {
        PushCommand::Key { file, team, key_id } => pair::push_key(&mut client, &file, &team, key_id.as_deref()).await,
        PushCommand::Off => pair::push_off(&mut client).await,
    }
}

/// `bastion voice` (CONTRACTS-10.md section 4), on the local socket. The
/// key is read before the connection, so the question on a terminal comes
/// first.
async fn voice_command(paths: &Paths, command: VoiceCommand) -> Result<(), String> {
    match command {
        VoiceCommand::Key { agent } => {
            let key = tokio::task::spawn_blocking(voice::key_from_stdin)
                .await
                .map_err(|error| format!("stdin: {error}"))??;
            let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
            voice::voice_key(&mut client, &agent, key).await
        }
        VoiceCommand::Off => {
            let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
            voice::voice_off(&mut client).await
        }
    }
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
                ..Default::default()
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
        WorkspaceCommand::Ports { id } => {
            let id = find(&id)?;
            for port in snapshot
                .ports
                .iter()
                .filter(|list| list.workspace_id == id)
                .flat_map(|list| &list.ports)
            {
                println!("{}  {}  {}  {}", port.port, port.address, port.pid, port.command);
            }
        }
        WorkspaceCommand::Git { id, fetched } => {
            let state = tool::git_state(&mut client, &find(&id)?, fetched).await?;
            println!(
                "{}  behind {}  ahead {}  {}",
                state.branch, state.behind, state.ahead, state.fetch_error
            );
        }
        WorkspaceCommand::Archive {
            id,
            preview,
            delete,
            share,
        } => {
            let workspace_id = find(&id)?;
            let ask = Body::PreviewArchive(pb::PreviewArchive {
                workspace_id: workspace_id.clone(),
            });
            let seen = match tool::command(&mut client, ask).await? {
                Outcome::ArchivePreview(seen) => seen,
                other => return Err(format!("the engine answered {other:?}")),
            };
            for entry in &seen.lost {
                let why = entry.why().as_str_name().trim_start_matches("LOST_WHY_").to_lowercase();
                println!("{why:<12}  {:>12}  {}", entry.bytes, entry.path);
            }
            if preview {
                for chat in &seen.running_chats {
                    println!("running       chat      {chat}");
                }
                for terminal in &seen.live_terminals {
                    println!("live          terminal  {terminal}");
                }
            } else {
                // An option that names no entry would be a choice that the owner thinks he made.
                if let Some(unknown) = delete
                    .iter()
                    .chain(&share)
                    .find(|path| !seen.lost.iter().any(|entry| entry.path == **path))
                {
                    return Err(format!("\"{unknown}\" is not an entry of the list above"));
                }
                let choices = seen
                    .lost
                    .iter()
                    .map(|entry| pb::ArchiveChoice {
                        path: entry.path.clone(),
                        choice: if delete.contains(&entry.path) {
                            pb::LostChoice::Delete
                        } else if share.contains(&entry.path) {
                            pb::LostChoice::MoveToShared
                        } else {
                            pb::LostChoice::Keep
                        } as i32,
                    })
                    .collect();
                print(tool::command(&mut client, Body::ArchiveWorkspace(pb::ArchiveWorkspace { workspace_id, choices })).await?)?;
            }
        }
        WorkspaceCommand::Restore { id } => print(
            tool::command(
                &mut client,
                Body::RestoreWorkspace(pb::RestoreWorkspace { workspace_id: find(&id)? }),
            )
            .await?,
        )?,
        WorkspaceCommand::Delete { id, name } => {
            tool::command(
                &mut client,
                Body::DeleteWorkspace(pb::DeleteWorkspace {
                    workspace_id: find(&id)?,
                    name,
                    // The second confirmation of a changed old copy is the app's (CONTRACTS-8.md 7.12).
                    even_if_changed: false,
                }),
            )
            .await?;
        }
    }
    client.close().await;
    Ok(())
}

/// The TZif file of the local zone of this host, for the times that the
/// tool prints; `None` (the times are UTC) when it cannot be read.
fn local_zone() -> Option<Vec<u8>> {
    std::fs::read("/etc/localtime").ok()
}

/// `bastion starts` (CONTRACTS-12.md section 6): the newest `last` starts
/// of the host (at most `CHAT_STARTS_LIST_MAX`), the slowest first.
async fn starts(paths: &Paths, last: u32) -> Result<(), String> {
    use pb::command::Body;
    use pb::command_result::Result as Outcome;
    let most = bastion_core::limits::CHAT_STARTS_LIST_MAX;
    if last == 0 || last as usize > most {
        return Err(format!("--last is 1 to {most}"));
    }
    let mut client = tool::connect(paths).await.map_err(tool::text_of)?;
    let body = Body::ListChatStarts(pb::ListChatStarts {
        chat_id: String::new(),
        limit: last,
    });
    let list = match tool::command(&mut client, body).await? {
        Outcome::ChatStarts(list) => list,
        other => return Err(format!("the engine answered {other:?}")),
    };
    let zone = local_zone();
    for line in tool::starts_lines(&list.starts, |ms| bastion_work::chats::local_time(ms, zone.as_deref())) {
        println!("{line}");
    }
    client.close().await;
    Ok(())
}

/// The chat of the store whose ID starts with `start`, for the commands
/// that read the files of the root with no engine.
fn stored_chat(store: &bastion_store::Store, start: &str) -> Result<String, String> {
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
            let store = bastion_store::Store::open_read_only(&paths.store()).map_err(|error| error.to_string())?;
            let chat_id = stored_chat(&store, chat)?;
            let zone = local_zone();
            for record in bastion_work::chats::raw_records(paths, &chat_id).map_err(|error| error.message)? {
                println!(
                    "{:>6}  {}  {}  {}:{}  {}",
                    record.seq,
                    bastion_work::chats::local_time(record.ts_ms, zone.as_deref()),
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
            // An engine may have the store open: a tool of another build
            // must not migrate it, nor put a backup in its place.
            let store =
                bastion_store::Store::open_same_version(&paths.store()).map_err(|error| format!("{}: {error}", paths.store().display()))?;
            let chat_id = stored_chat(&store, chat)?;
            let events = bastion_work::chats::rebuild_usage(&store, paths, &chat_id).map_err(|error| error.message)?;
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
        ChatCommand::New {
            workspace,
            model,
            account,
            agent,
        } => {
            let workspace = tool::pick(&snapshot.workspaces, |w| &w.workspace_id, &workspace, "workspace")?;
            let body = Body::CreateChat(pb::CreateChat {
                workspace_id: workspace.workspace_id.clone(),
                account: account.unwrap_or_default(),
                model: model.unwrap_or_default(),
                effort: String::new(),
                agent: agent.unwrap_or_default(),
            });
            match tool::command(&mut client, body).await? {
                Outcome::Chat(chat) => println!("{}", chat.chat_id),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
        ChatCommand::Send { chat, text, attach, steer } => {
            let chat_id = find(&chat)?;
            let workspace_id = snapshot
                .chats
                .iter()
                .find(|c| c.chat_id == chat_id)
                .map(|c| c.workspace_id.clone())
                .unwrap_or_default();
            let mut blocks = vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text(text)),
            }];
            for file in attach {
                let attachment = tool::upload(&mut client, &workspace_id, &file).await?;
                blocks.push(pb::PromptBlock {
                    block: Some(pb::prompt_block::Block::Attachment(attachment)),
                });
            }
            let body = Body::SendPrompt(pb::SendPrompt {
                steer,
                chat_id,
                prompt_id: new_id(),
                blocks,
            });
            match tool::command(&mut client, body).await? {
                Outcome::Prompt(prompt) => println!("{}", prompt.prompt_id),
                other => return Err(format!("the engine answered {other:?}")),
            }
        }
        ChatCommand::Model { chat, model } => {
            let body = Body::UpdateChat(pb::UpdateChat {
                chat_id: find(&chat)?,
                title: None,
                model: Some(model),
                effort: None,
                account: None,
                new_session: None,
                continue_at_reset: None,
            });
            tool::command(&mut client, body).await?;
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
                choice_id: String::new(),
            });
            tool::command(&mut client, body).await?;
        }
        ChatCommand::Deny { chat, request, message } => {
            let body = Body::AnswerApproval(pb::AnswerApproval {
                chat_id: find(&chat)?,
                request_id: request,
                decision: pb::ApprovalOption::Deny as i32,
                message: message.unwrap_or_default(),
                choice_id: String::new(),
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
        ChatCommand::Timings { chat } => {
            let body = Body::ListChatStarts(pb::ListChatStarts {
                chat_id: find(&chat)?,
                limit: 0,
            });
            let list = match tool::command(&mut client, body).await? {
                Outcome::ChatStarts(list) => list,
                other => return Err(format!("the engine answered {other:?}")),
            };
            let zone = local_zone();
            for line in tool::timings_lines(&list.starts, |ms| bastion_work::chats::local_time(ms, zone.as_deref())) {
                println!("{line}");
            }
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
                check: pb::CheckpointCheck::Unspecified as i32,
            });
            println!("{}", restored(n, tool::command(&mut client, body).await?)?);
        }
    }
    client.close().await;
    Ok(())
}

/// What `checkpoint restore` prints for the answer of the engine, or the
/// error that `run` prints with a status that is not 0. The result
/// `check_needed` restored nothing (CONTRACTS-5.md section 16 rule 5), and
/// this cli has no flag for a restore without the check: it says so, and
/// is never taken for a success.
fn restored(n: u32, outcome: pb::command_result::Result) -> Result<String, String> {
    use pb::command_result::Result as Outcome;
    match outcome {
        Outcome::Checkpoint(saved) => Ok(format!("restored to {n}. The state before is checkpoint {}", saved.n)),
        Outcome::CheckNeeded(needed) => {
            let about = match needed.estimated_ms {
                0 => String::new(),
                ms => format!(" (about {} seconds)", ms.div_ceil(1_000)),
            };
            Err(format!(
                "checkpoint {} was not restored: the check of its files would take longer than the engine waits{about}. \
                 Restore it from the app, which offers to restore without the check",
                needed.n
            ))
        }
        other => Err(format!("the engine answered {other:?}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// E61 round 2, item 14: `check_needed` is an error of the command
    /// (`run` prints it on stderr and ends with a status that is not 0),
    /// with what it means and how to go on.
    #[test]
    fn e61_checkpoint_restore_with_check_needed_fails_and_says_why() {
        use pb::command_result::Result as Outcome;
        let needed = |estimated_ms| Outcome::CheckNeeded(pb::CheckNeeded { n: 4, estimated_ms });
        let text = restored(4, needed(0)).expect_err("nothing was restored");
        assert_eq!(
            text,
            "checkpoint 4 was not restored: the check of its files would take longer than the engine waits. \
             Restore it from the app, which offers to restore without the check"
        );
        let text = restored(4, needed(41_200)).expect_err("nothing was restored");
        assert!(text.contains("longer than the engine waits (about 42 seconds)"), "{text}");
        assert_eq!(format!("{:?}", fail(&text)), format!("{:?}", ExitCode::FAILURE));
        let done = Outcome::Checkpoint(pb::Checkpoint {
            n: 9,
            ..Default::default()
        });
        assert_eq!(
            restored(4, done).expect("a restore"),
            "restored to 4. The state before is checkpoint 9"
        );
    }
}
