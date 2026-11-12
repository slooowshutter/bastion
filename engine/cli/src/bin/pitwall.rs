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
        TermCommand::Open { folder } => println!("{}", tool::open(&mut client, &folder).await?.terminal_id),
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
