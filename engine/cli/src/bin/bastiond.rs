//! Card E11 (lead). The engine: `bastiond --role host|local --root <dir>`.
//! CONTRACTS.md sections 9.3 and 11.

use std::fs::File;
use std::io::Write;
use std::net::SocketAddr;
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::Mutex;
use std::time::Duration;

use bastion_core::{BUILD, Paths, VERSION, limits};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use bastion_net::local::LocalListener;
use bastion_net::ws::{self, TailscaleIdentity};
use bastion_term::registry::{Registry, RegistryOptions};
use clap::{Parser, ValueEnum};
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::watch;

/// How long the stop waits for the connections to send their `goodbye`.
const GOODBYE_WAIT: Duration = Duration::from_secs(2);

#[derive(Parser)]
#[command(name = "bastiond", about = "The Bastion engine", disable_version_flag = true)]
struct Args {
    /// Prints the build string and ends.
    #[arg(long)]
    build: bool,
    /// Prints the release number and ends: 0 for a build that is not a release (CONTRACTS-24.md 2.2).
    #[arg(long)]
    version: bool,
    /// `host`: the local socket and the tailnet. `local`: the local socket only.
    /// `keeper`: no engine at all, the Keeper of the engine of this root.
    #[arg(long, value_enum, required_unless_present_any = ["build", "version"])]
    role: Option<Role>,
    /// The folder of this engine. Its files are in `<root>/state`.
    #[arg(long, required_unless_present_any = ["build", "version"])]
    root: Option<PathBuf>,
    /// The port on the tailnet addresses, for the role `host`.
    #[arg(long, default_value_t = limits::PORT_STABLE)]
    port: u16,
    /// The name of this host for people. Default: the name of the computer.
    #[arg(long)]
    name: Option<String>,
    /// Ends in the planned way when the standard input closes. The app
    /// starts its Local engine with this and holds the other end, so the
    /// engine never lives on after the app, also when the app crashes.
    #[arg(long)]
    with_parent: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, ValueEnum)]
enum Role {
    Host,
    Local,
    Keeper,
}

fn main() -> ExitCode {
    let args = match Args::try_parse() {
        Ok(args) => args,
        Err(error) if !error.use_stderr() => error.exit(),
        Err(error) => return fail(&one_line(&error.to_string())),
    };
    if args.build {
        println!("{BUILD}");
        return ExitCode::SUCCESS;
    }
    if args.version {
        println!("{VERSION}");
        return ExitCode::SUCCESS;
    }
    let (Some(role), Some(root)) = (args.role, args.root.clone()) else {
        return fail("--role and --root are needed");
    };
    let runtime = match tokio::runtime::Runtime::new() {
        Ok(runtime) => runtime,
        Err(error) => return fail(&format!("the runtime did not start: {error}")),
    };
    let result = match role {
        Role::Keeper => runtime.block_on(run_keeper(Paths::new(root))),
        _ => runtime.block_on(run(role, Paths::new(root), args.port, args.name, args.with_parent)),
    };
    // Tasks that still block (a terminal that reads) must not hold the exit.
    runtime.shutdown_background();
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            tracing::error!(%error, "bastiond ends with an error");
            fail(&error)
        }
    }
}

fn fail(message: &str) -> ExitCode {
    eprintln!("bastiond: {message}");
    ExitCode::FAILURE
}

/// The first line of a `clap` error, without its "error: " head.
fn one_line(text: &str) -> String {
    let line = text.lines().next().unwrap_or_default();
    line.strip_prefix("error: ").unwrap_or(line).to_string()
}

async fn run(role: Role, paths: Paths, port: u16, name: Option<String>, with_parent: bool) -> Result<(), String> {
    make_state_folder(&paths)?;
    start_log(&paths)?;

    // The role `host` needs its tailnet addresses before anything else: an
    // engine that cannot listen there does not start (section 11.1, check 1).
    let tailnet = match role {
        // The role `keeper` never comes here: `main` runs `run_keeper`.
        Role::Local | Role::Keeper => None,
        Role::Host => {
            let me = TailscaleIdentity::load().await.map_err(|e| e.message)?;
            let addresses: Vec<SocketAddr> = me.addresses.iter().map(|ip| SocketAddr::new(*ip, port)).collect();
            let listeners = ws::bind(&addresses).await.map_err(|e| e.message)?;
            let names: Vec<String> = me.names.iter().map(|name| format!("{name}:{port}")).collect();
            Some((listeners, names, me.identity, addresses))
        }
    };

    // The local socket also says that no other engine runs on this root, so
    // it comes before the terminals.
    let local = LocalListener::bind(&paths.socket()).map_err(|error| match error.kind() {
        std::io::ErrorKind::AddrInUse => format!("another engine runs on the root {}", paths.root().display()),
        _ => format!("the local socket: {error}"),
    })?;

    let devices = DeviceStore::open(&paths.devices_file()).map_err(|e| e.message)?;
    // Part 20 (CONTRACTS-8.md 20.1): the host reads its tailnet with the same program.
    if let Some((_, _, identity, _)) = &tailnet {
        devices.links().set_program(identity.program());
    }
    make_cli_token(&paths, &devices)?;
    // The host key: loaded or made now, so a key file that does not parse
    // stops the engine at its start (CONTRACTS-7.md 3.1).
    let keyed = devices.clone();
    tokio::task::spawn_blocking(move || bastion_net::keys::load_at_start(&keyed))
        .await
        .map_err(|error| format!("loading the host key: {error}"))?
        .map_err(|e| e.message)?;
    // The store of part 2 (CONTRACTS-2.md section 2). The terminals of this
    // engine are in it, and the Keeper of this root holds their PTYs.
    let now_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let store =
        bastion_store::Store::open(&paths.store(), now_ms).map_err(|error| format!("the store {}: {error}", paths.store().display()))?;
    let store = std::sync::Arc::new(Mutex::new(store));
    let home = std::env::var_os("HOME").map(PathBuf::from).ok_or("the engine has no HOME")?;
    let mut options = RegistryOptions::new(paths.clone());
    options.store = Some(store.clone());
    options.keeper_socket = Some(paths.keeper_socket());
    options.restart_place = Some(bastion_work::engine::restart_place(store.clone(), paths.clone(), home.clone()));
    let registry = Registry::load(options).await.map_err(|e| e.message)?;
    // The engine of part 2, above the registry: projects and workspaces
    // (CONTRACTS-2.md section 5). `git` and `gh` come from the PATH of the
    // engine. With one of them missing, the commands that need it say so.
    let tools = bastion_work::tools::Tools::find(&std::env::var("PATH").unwrap_or_default());
    if let Err(error) = &tools {
        tracing::warn!(%error, "projects need git and gh");
    }
    // The role reaches the engine for the guard of `run_device_command`
    // (CONTRACTS-4.md 14.5 rule 1).
    let engine_role = match role {
        Role::Local => bastion_work::engine::EngineRole::Local,
        Role::Host | Role::Keeper => bastion_work::engine::EngineRole::Host,
    };
    let options = bastion_work::engine::EngineOptions {
        paths: paths.clone(),
        store,
        registry: registry.clone(),
        tools,
        documents_synced: finder_syncs("FXICloudDriveDocuments").await,
        desktop_synced: finder_syncs("FXICloudDriveDesktop").await,
        home,
    };
    let engine = bastion_work::engine::Engine::start_with(options, bastion_work::engine::Waits::default(), engine_role)
        .await
        .map_err(|e| e.message)?;

    let (stopping, stopped) = watch::channel(false);
    let host = Host {
        name: name.filter(|name| !name.is_empty()).unwrap_or_else(computer_name),
        build: BUILD.to_string(),
        devices,
        registry: registry.clone(),
        stopping: stopped,
    };
    tracing::info!(build = BUILD, version = VERSION, root = %paths.root().display(), host = %host.name, "the engine runs");
    // Part 24 (CONTRACTS-24.md 4.1): a host takes the new releases by itself.
    if role == Role::Host && cfg!(target_os = "macos") {
        tokio::spawn(look_for_updates(paths.clone()));
    }

    let local_task = tokio::spawn(accept_local(local, host.clone()));
    let mut tailnet_task = match tailnet {
        Some((listeners, names, identity, addresses)) => {
            tracing::info!(?addresses, "listening on the tailnet");
            tokio::spawn(ws::serve(listeners, names, identity, host))
        }
        None => {
            drop(host);
            // The role `local` has no tailnet listener: this never ends.
            tokio::spawn(std::future::pending())
        }
    };

    let mut terminate = signal(SignalKind::terminate()).map_err(|e| format!("signals: {e}"))?;
    let mut interrupt = signal(SignalKind::interrupt()).map_err(|e| format!("signals: {e}"))?;
    let mut hangup = signal(SignalKind::hangup()).map_err(|e| format!("signals: {e}"))?;
    let result = tokio::select! {
        _ = parent_gone(with_parent) => {
            tracing::info!("the standard input closed: the parent is gone");
            Ok(())
        }
        _ = terminate.recv() => Ok(()),
        _ = interrupt.recv() => Ok(()),
        _ = hangup.recv() => Ok(()),
        ended = &mut tailnet_task => Err(match ended {
            Ok(error) => error.message,
            Err(error) => format!("the tailnet listener: {error}"),
        }),
    };

    // The planned stop (section 9.3): no new connection, `goodbye` to every
    // client, every agent process and every terminal stopped, the state
    // file, then the socket.
    tracing::info!("the engine stops");
    tailnet_task.abort();
    let _ = tailnet_task.await;
    let _ = stopping.send(true);
    let local = local_task.await;
    // Each connection holds a receiver until it has sent its `goodbye`.
    if tokio::time::timeout(GOODBYE_WAIT, stopping.closed()).await.is_err() {
        tracing::warn!("a connection did not end in time");
    }
    // Part 3: an agent process does not live through a restart of the
    // engine (CONTRACTS-3.md 6.2). Each one is stopped, and its chat says so.
    engine.stop_agents().await;
    registry.shutdown().await;
    drop(local);
    tracing::info!("the engine stopped");
    result
}

/// Part 24 (CONTRACTS-24.md 4.1): `bastion update` of this root after
/// `UPDATE_FIRST_LOOK`, then every `UPDATE_LOOK_EVERY`. Each run is the
/// leader of a process group of its own: the script that it runs stops this
/// engine, and launchd stops the whole group of a job that it stops. Its
/// lines go to `state/update.log`. macOS only: systemd stops every process
/// of a unit, the run with it.
async fn look_for_updates(paths: Paths) {
    let tool = paths.root().join("bin").join("bastion");
    tokio::time::sleep(limits::UPDATE_FIRST_LOOK).await;
    if !tokio::fs::try_exists(&tool).await.unwrap_or(false) {
        tracing::info!(tool = %tool.display(), "no tool beside the engine: no look for new releases");
        return;
    }
    loop {
        if let Err(error) = start_update(&paths, &tool).await {
            tracing::warn!(%error, "bastion update did not start");
        }
        tokio::time::sleep(limits::UPDATE_LOOK_EVERY).await;
    }
}

/// One run of `bastion update`, not waited for: a task reaps it.
async fn start_update(paths: &Paths, tool: &Path) -> Result<(), String> {
    let file = paths.state().join("update.log");
    let log = tokio::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(&file)
        .await
        .map_err(|error| format!("{}: {error}", file.display()))?
        .into_std()
        .await;
    let errors = log.try_clone().map_err(|error| format!("{}: {error}", file.display()))?;
    let mut child = tokio::process::Command::new(tool)
        .arg("--root")
        .arg(paths.root())
        .arg("update")
        .stdin(std::process::Stdio::null())
        .stdout(log)
        .stderr(errors)
        .process_group(0)
        .spawn()
        .map_err(|error| format!("{}: {error}", tool.display()))?;
    tokio::spawn(async move {
        match child.wait().await {
            Ok(status) if !status.success() => tracing::warn!(%status, "bastion update failed: state/update.log says why"),
            Ok(_) => {}
            Err(error) => tracing::warn!(%error, "bastion update was not waited for"),
        }
    });
    Ok(())
}

/// With `--with-parent`: returns when the standard input closes, which is
/// when the process that started the engine ends or lets go of it. Without:
/// never returns.
async fn parent_gone(with_parent: bool) {
    if !with_parent {
        return std::future::pending().await;
    }
    let mut stdin = tokio::io::stdin();
    let mut buf = [0u8; 256];
    // What the parent writes means nothing. Only the end counts.
    while matches!(tokio::io::AsyncReadExt::read(&mut stdin, &mut buf).await, Ok(n) if n > 0) {}
}

/// True when the Finder setting says that iCloud syncs that folder
/// (CONTRACTS-2.md section 5.4). On Linux, and when the setting cannot be
/// read, the answer is false.
async fn finder_syncs(key: &str) -> bool {
    if !cfg!(target_os = "macos") {
        return false;
    }
    let read = tokio::process::Command::new("/usr/bin/defaults")
        .args(["read", "com.apple.finder", key])
        .stdin(std::process::Stdio::null())
        .output()
        .await;
    matches!(read, Ok(output) if String::from_utf8_lossy(&output.stdout).trim() == "1")
}

/// The role `keeper` (CONTRACTS-2.md section 8.1): holds PTY masters for the
/// engine of this root, on `state/keeper.sock`, until SIGTERM or SIGINT.
async fn run_keeper(paths: Paths) -> Result<(), String> {
    make_state_folder(&paths)?;
    let socket = paths.keeper_socket();
    let refused = || format!("another Keeper runs on {}", socket.display());
    // One Keeper for each root: it holds a lock for its whole life, and only
    // the holder touches the socket. A probe, a removal and a bind are three
    // steps, and two starters could each remove the socket of the other. The
    // Keeper opens no other file than its log (8.1), so the log is the lock.
    // The system lets go of it when the process ends, also in a crash.
    let mut log = lock_log(&paths.keeper_log())?.ok_or_else(refused)?;
    // A socket file with a Keeper behind it: this one must not take its
    // place, or every terminal that it holds would be lost. A Keeper of an
    // older build holds no lock, so the probe stays.
    if tokio::net::UnixStream::connect(&socket).await.is_ok() {
        return Err(refused());
    }
    if move_log_aside(&paths.keeper_log()) {
        log = lock_log(&paths.keeper_log())?.ok_or_else(refused)?;
    }
    let writer = log
        .try_clone()
        .map_err(|error| format!("the log {}: {error}", paths.keeper_log().display()))?;
    start_log_to(writer)?;
    match std::fs::remove_file(&socket) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(format!("the old socket {}: {error}", socket.display())),
    }
    let listener = tokio::net::UnixListener::bind(&socket).map_err(|error| format!("the socket {}: {error}", socket.display()))?;
    std::fs::set_permissions(&socket, std::fs::Permissions::from_mode(0o600))
        .map_err(|error| format!("the mode of {}: {error}", socket.display()))?;
    let mut terminate = signal(SignalKind::terminate()).map_err(|error| format!("the signal handler: {error}"))?;
    let mut interrupt = signal(SignalKind::interrupt()).map_err(|error| format!("the signal handler: {error}"))?;
    // A hang-up must not end the Keeper: with this handler in place the
    // signal does nothing.
    let _hangup = signal(SignalKind::hangup()).map_err(|error| format!("the signal handler: {error}"))?;
    tracing::info!(build = BUILD, socket = %socket.display(), "the Keeper runs");
    bastion_term::keeper::serve(listener, async {
        tokio::select! {
            _ = terminate.recv() => {}
            _ = interrupt.recv() => {}
        }
    })
    .await;
    // The lock is still held, so the socket is still the one of this Keeper.
    if let Err(error) = std::fs::remove_file(&socket) {
        tracing::warn!(%error, "the socket of the Keeper could not be removed");
    }
    drop(log);
    Ok(())
}

/// Opens a log and takes its lock. `None` when another process holds it.
fn lock_log(path: &Path) -> Result<Option<File>, String> {
    let failed = |error: std::io::Error| format!("the log {}: {error}", path.display());
    loop {
        let file = open_log(path)?;
        match file.try_lock() {
            Ok(()) => {}
            Err(std::fs::TryLockError::WouldBlock) => return Ok(None),
            Err(std::fs::TryLockError::Error(error)) => return Err(failed(error)),
        }
        // The Keeper that held the lock may have moved this file aside
        // before it let go: a lock on a file that is not the log holds
        // nothing, so the open starts again.
        let held = file.metadata().map_err(failed)?;
        match std::fs::metadata(path) {
            Ok(now) if (now.dev(), now.ino()) == (held.dev(), held.ino()) => return Ok(Some(file)),
            Ok(_) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(failed(error)),
        }
    }
}

/// Takes connections on the local socket until the engine stops. It gives the
/// listener back, so the socket file stays until the very end of the stop.
async fn accept_local(listener: LocalListener, host: Host) -> LocalListener {
    let mut stopping = host.stopping.clone();
    loop {
        let accepted = tokio::select! {
            accepted = listener.accept() => accepted,
            // The guard of the watch value ends inside this block.
            _ = async { let _ = stopping.wait_for(|stopping| *stopping).await; } => return listener,
        };
        match accepted {
            Ok((rx, tx)) => {
                tokio::spawn(conn::serve(rx, tx, "local socket".to_string(), Via::Local, host.clone()));
            }
            Err(error) => {
                tracing::warn!(%error, "the local socket did not take a connection");
                tokio::time::sleep(limits::ACCEPT_RETRY_WAIT).await;
            }
        }
    }
}

fn make_state_folder(paths: &Paths) -> Result<(), String> {
    let state = paths.state();
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&state)
        .and_then(|()| std::fs::set_permissions(&state, std::fs::Permissions::from_mode(0o700)))
        .map_err(|error| format!("the state folder {}: {error}", state.display()))
}

/// The log goes to `state/bastiond.log`. `BASTION_LOG` sets the level, for
/// example `debug` or `bastion_net=trace`.
fn start_log(paths: &Paths) -> Result<(), String> {
    start_log_at(paths.log_file())
}

fn start_log_at(path: PathBuf) -> Result<(), String> {
    move_log_aside(&path);
    start_log_to(open_log(&path)?)
}

// ponytail: one old file and a check at the start only. One file a day with a
// cleanup by age comes with docs/TODO.md section 17.
/// A log larger than `ENGINE_LOG_BYTES` moves to `.log.1`, in place of the
/// older one. True when it moved.
fn move_log_aside(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|meta| meta.len() > limits::ENGINE_LOG_BYTES)
        && std::fs::rename(path, path.with_extension("log.1")).is_ok()
}

fn open_log(path: &Path) -> Result<File, String> {
    std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(path)
        .map_err(|error| format!("the log {}: {error}", path.display()))
}

/// The network libraries never log below `info`, whatever the level: at
/// `debug` and `trace` they write the head of each request, and its headers
/// carry keys (Azure Speech's, CONTRACTS-23.md) and signed addresses.
const QUIET_LIBRARIES: &str = "tungstenite=info,tokio_tungstenite=info,hyper=info,hyper_util=info,h2=info,rustls=info";

/// The filter of `level`, with `QUIET_LIBRARIES`.
fn filter_of(level: &str) -> tracing_subscriber::EnvFilter {
    tracing_subscriber::EnvFilter::new(format!("{level},{QUIET_LIBRARIES}"))
}

fn start_log_to(file: File) -> Result<(), String> {
    let filter = match std::env::var("BASTION_LOG") {
        Ok(level) if !level.trim().is_empty() => filter_of(&level),
        _ => filter_of("info"),
    };
    // The writer comes before the filter: the reload layer is typed with it.
    let builder = tracing_subscriber::fmt()
        .with_ansi(false)
        .with_writer(Mutex::new(file))
        .with_env_filter(filter)
        .with_filter_reloading();
    let handle = builder.reload_handle();
    builder.try_init().map_err(|error| format!("the log: {error}"))?;
    // The level that the app sets applies at once (CONTRACTS-12.md 10.2).
    bastion_core::log_level::install(Box::new(move |level| {
        handle
            .reload(filter_of(level))
            .map_err(|error| bastion_core::EngineError::internal("the log level", error))
    }))
    .map_err(|error| error.message)
}

/// Makes `state/cli.token` when the file is missing or its token is not the
/// token of the device `cli` any more (section 9.1).
fn make_cli_token(paths: &Paths, devices: &DeviceStore) -> Result<(), String> {
    let file = paths.cli_token();
    if let Ok(token) = std::fs::read_to_string(&file)
        && devices.check(CLI_DEVICE_ID, token.trim()) == DeviceCheck::Ok
    {
        return Ok(());
    }
    let token = devices.issue(CLI_DEVICE_ID, "cli").map_err(|e| e.message)?;
    let tmp = file.with_extension("token.tmp");
    let write = || -> std::io::Result<()> {
        let mut handle = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&tmp)?;
        std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600))?;
        writeln!(handle, "{token}")?;
        handle.sync_all()?;
        std::fs::rename(&tmp, &file)
    };
    write().map_err(|error| format!("the token of the tool {}: {error}", file.display()))
}

/// The name of this computer, without the `.local` of macOS.
fn computer_name() -> String {
    let name = rustix::system::uname().nodename().to_string_lossy().into_owned();
    let name = name.strip_suffix(".local").unwrap_or(&name);
    if name.is_empty() {
        "Bastion host".to_string()
    } else {
        name.to_string()
    }
}
