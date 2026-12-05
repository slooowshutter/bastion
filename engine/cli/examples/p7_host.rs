//! Card E711. A host on loopback for the iPhone app in the Simulator, with a
//! stand-in `claude` (CONTRACTS-7.md 16.1). It runs the real engine on
//! `127.0.0.1`, with the loopback test listener and an owner that is always
//! the owner: **for tests: anyone on this Mac can pair**. The local socket of
//! its root serves `bastion pair new`, `pair list`, `pair allow`, `chat read`
//! and `token list`; the host key of `<root>/state/host_key.p8` is made at the
//! first start and kept across restarts. It sets up one project of kind
//! `FOLDER`, one workspace and one chat whose `claude` is a stand-in that asks
//! for one `Bash` approval after each prompt, after `--approval-delay-ms`
//! (default 3000).
//!
//! It listens on `127.0.0.1` only: `--port 0` lets the system pick a port and
//! the printed line holds the real address; the default is 49000, the port of
//! the Simulator, with 49001 as its fallback. It runs until it gets SIGINT,
//! SIGTERM or SIGHUP, then stops the engine cleanly; with `--with-parent` it
//! also stops when the process that started it ends (the same watch of
//! standard input as `bastiond`), so a killed test leaves nothing behind.
//!
//! The connection lines are the engine's own log on standard error: an open
//! line names the device (`connection ready … device=…`); a close line names
//! only the peer, because the engine cannot know the device at close without a
//! change of `conn.rs`, and a person matches it by the peer port. The local
//! socket connections of this example print their own open and close lines.
//!
//!     cargo run -p bastion-cli --example p7_host -- --root /tmp/p7-try

use std::io::Write as _;
use std::net::SocketAddr;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};
use std::process::ExitCode;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_core::{BUILD, Paths};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceCheck, DeviceStore};
use bastion_net::local::LocalListener;
use bastion_net::ws::{self, PeerIdentity};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_term::registry::{Caller, Registry, RegistryOptions, Upper};
use clap::Parser;
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::watch;

/// How long the stop waits for the connections to send their `goodbye`
/// (the planned stop of `bastiond`).
const GOODBYE_WAIT: Duration = Duration::from_secs(2);

/// The first line, on standard error and on standard output (16.1).
const WARNING: &str = "for tests: anyone on this Mac can pair";

#[derive(Parser)]
#[command(
    name = "p7_host",
    about = "A host on loopback for the Simulator (card E711)",
    disable_version_flag = true
)]
struct Args {
    /// The folder of this engine. Its files are in `<root>/state`.
    #[arg(long)]
    root: PathBuf,
    /// The loopback port. `0` lets the system pick. The default 49000 is the
    /// port of the Simulator, with 49001 as its fallback when it is taken.
    #[arg(long, default_value_t = 49000)]
    port: u16,
    /// How long the stand-in `claude` waits before it asks for an approval.
    #[arg(long, default_value_t = 3000)]
    approval_delay_ms: u64,
    /// Ends in the planned way when the standard input closes: the process
    /// that started this example is gone. A test passes it, so a test that is
    /// killed leaves nothing behind.
    #[arg(long)]
    with_parent: bool,
}

/// Every peer of the loopback listener is the owner (16.1).
struct Anyone;

impl PeerIdentity for Anyone {
    async fn is_owner(&self, _peer: SocketAddr) -> bool {
        true
    }

    async fn machine_name(&self, _peer: SocketAddr) -> String {
        String::new()
    }
}

fn main() -> ExitCode {
    let args = match Args::try_parse() {
        Ok(args) => args,
        Err(error) if !error.use_stderr() => error.exit(),
        Err(error) => {
            let text = error.to_string();
            let line = text.lines().next().unwrap_or_default();
            eprintln!("p7_host: {}", line.strip_prefix("error: ").unwrap_or(line));
            return ExitCode::FAILURE;
        }
    };
    let runtime = match tokio::runtime::Runtime::new() {
        Ok(runtime) => runtime,
        Err(error) => {
            eprintln!("p7_host: the runtime did not start: {error}");
            return ExitCode::FAILURE;
        }
    };
    let code = runtime.block_on(run(args));
    runtime.shutdown_background();
    match code {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("p7_host: {error}");
            ExitCode::FAILURE
        }
    }
}

/// A blocking `std::fs` or store step, off the async runtime (AGENTS.md
/// rule 9). The closure gives a `String` error.
async fn blocking<T, F>(step: F) -> Result<T, String>
where
    F: FnOnce() -> Result<T, String> + Send + 'static,
    T: Send + 'static,
{
    tokio::task::spawn_blocking(step)
        .await
        .map_err(|error| format!("a blocking step: {error}"))?
}

async fn run(args: Args) -> Result<(), String> {
    // The first line on both streams is the loopback note (16.1), before the
    // engine makes any log line.
    eprintln!("{WARNING}");
    println!("{WARNING}");

    let root = args.root.clone();
    let paths = Paths::new(root.clone());
    let state_paths = paths.clone();
    blocking(move || make_state_folder(&state_paths)).await?;
    // The local socket also says that no other engine runs on this root, so it
    // is bound first: a second `p7_host` on a live root stops here and changes
    // nothing (as `bastiond` binds it before its own work).
    let local = LocalListener::bind(&paths.socket()).map_err(|error| match error.kind() {
        std::io::ErrorKind::AddrInUse => format!("another engine runs on the root {}", paths.root().display()),
        _ => format!("the local socket: {error}"),
    })?;
    // The stand-in and its naming come before the engine starts (16.1).
    let claude_paths = paths.clone();
    let delay = args.approval_delay_ms;
    blocking(move || write_claude(&claude_paths, delay)).await?;
    start_log();

    let device_paths = paths.clone();
    let devices = blocking(move || DeviceStore::open(&device_paths.devices_file()).map_err(|e| e.message)).await?;
    let token_paths = paths.clone();
    let token_devices = devices.clone();
    blocking(move || make_cli_token(&token_paths, &token_devices)).await?;
    let keyed = devices.clone();
    tokio::task::spawn_blocking(move || bastion_net::keys::load_at_start(&keyed))
        .await
        .map_err(|error| format!("loading the host key: {error}"))?
        .map_err(|e| e.message)?;

    let now_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let store_paths = paths.clone();
    let store = blocking(move || {
        bastion_store::Store::open(&store_paths.store(), now_ms)
            .map_err(|error| format!("the store {}: {error}", store_paths.store().display()))
    })
    .await?;
    let store = Arc::new(Mutex::new(store));
    let home = host_home(&root);
    let home_paths = home.clone();
    blocking(move || std::fs::create_dir_all(&home_paths).map_err(|error| format!("the home folder {}: {error}", home_paths.display())))
        .await?;

    let mut options = RegistryOptions::new(paths.clone());
    options.store = Some(store.clone());
    options.keeper_socket = Some(paths.keeper_socket());
    options.restart_place = Some(bastion_work::engine::restart_place(store.clone(), paths.clone(), home.clone()));
    let registry = Registry::load(options).await.map_err(|e| e.message)?;

    let tools = bastion_work::tools::Tools::find(&std::env::var("PATH").unwrap_or_default());
    let engine = bastion_work::engine::Engine::start_with(
        bastion_work::engine::EngineOptions {
            paths: paths.clone(),
            store,
            registry: registry.clone(),
            tools,
            home: home.clone(),
            documents_synced: false,
            desktop_synced: false,
        },
        bastion_work::engine::Waits::default(),
        bastion_work::engine::EngineRole::Host,
    )
    .await
    .map_err(|e| e.message)?;

    let (stopping, stopped) = watch::channel(false);
    let host = Host {
        name: "P7 host".to_string(),
        build: BUILD.to_string(),
        devices,
        registry: registry.clone(),
        stopping: stopped,
    };

    let local_task = tokio::spawn(accept_local(local, host.clone()));

    let address = listen(&host, args.port).await?;
    let chat_id = setup_chat(&engine, &paths, &home).await?;

    println!("listening on {address}");
    println!("chat {chat_id}");
    println!("to pair: bastion --root {} pair new", shell_word(&root.display().to_string()));

    let mut terminate = signal(SignalKind::terminate()).map_err(|e| format!("signals: {e}"))?;
    let mut interrupt = signal(SignalKind::interrupt()).map_err(|e| format!("signals: {e}"))?;
    let mut hangup = signal(SignalKind::hangup()).map_err(|e| format!("signals: {e}"))?;
    tokio::select! {
        _ = parent_gone(args.with_parent) => {
            tracing::info!("the standard input closed: the parent is gone");
        }
        _ = terminate.recv() => {}
        _ = interrupt.recv() => {}
        _ = hangup.recv() => {}
    }

    // The planned stop (CONTRACTS.md 9.3), as `bastiond` does it: no new
    // connection, `goodbye` to every client, every agent process stopped.
    tracing::info!("the engine stops");
    let _ = stopping.send(true);
    let local = match local_task.await {
        Ok(listener) => listener,
        Err(error) => {
            tracing::warn!(%error, "the local socket task did not end cleanly");
            return finish(&engine, &registry).await;
        }
    };
    // The planned stop waits for the `goodbye`s as `bastiond` does. The
    // loopback listener is a task of `ws` that this example cannot abort and
    // that holds a receiver of `stopping` for its whole life, so the wait
    // always reaches its end here: it is a real wait for the connections,
    // logged at `debug` because its end is the usual case for this host.
    if tokio::time::timeout(GOODBYE_WAIT, stopping.closed()).await.is_err() {
        tracing::debug!("the wait for the `goodbye`s reached its end");
    }
    let result = finish(&engine, &registry).await;
    drop(local);
    result
}

/// The agents and the registry of the engine, stopped (the tail of the
/// planned stop).
async fn finish(engine: &bastion_work::engine::Engine, registry: &Registry) -> Result<(), String> {
    engine.stop_agents().await;
    registry.shutdown().await;
    Ok(())
}

/// With `--with-parent`: returns when the standard input closes, which is
/// when the process that started the example ends or lets go of it. Without:
/// never returns (as `bastiond`).
async fn parent_gone(with_parent: bool) {
    if !with_parent {
        return std::future::pending().await;
    }
    let mut stdin = tokio::io::stdin();
    let mut buf = [0u8; 256];
    // What the parent writes means nothing. Only the end counts.
    while matches!(tokio::io::AsyncReadExt::read(&mut stdin, &mut buf).await, Ok(n) if n > 0) {}
}

/// The loopback listener of the host, on `port`, or one above it when the
/// port is taken (16.1: the fallback of 49000 is 49001). `0` lets the system
/// pick, and then there is no fallback.
async fn listen(host: &Host, port: u16) -> Result<SocketAddr, String> {
    match ws::listen_on_loopback_port_for_tests(Anyone, host.clone(), port).await {
        Ok(address) => Ok(address),
        Err(error) if error.kind() == std::io::ErrorKind::AddrInUse && port != 0 && port < u16::MAX => {
            ws::listen_on_loopback_port_for_tests(Anyone, host.clone(), port + 1)
                .await
                .map_err(|error| format!("the loopback port {port} and {}: {error}", port + 1))
        }
        Err(error) => Err(format!("the loopback port {port}: {error}")),
    }
}

/// The home folder of the engine: a sibling of the root (`<root>.home`),
/// because the engine refuses a project inside its own root. It is outside
/// `--root`, so it stays after a run; a test uses a temp root, whose parent
/// folder holds it and removes it. `<root>/claude` and `<root>/state` stay
/// the only files of the root itself.
fn host_home(root: &Path) -> PathBuf {
    match root.file_name() {
        Some(name) => root.with_file_name(format!("{}.home", name.to_string_lossy())),
        None => root.join("home"),
    }
}

/// Takes connections on the local socket until the engine stops. It gives the
/// listener back, so the socket file stays until the very end of the stop.
async fn accept_local(listener: LocalListener, host: Host) -> LocalListener {
    let mut stopping = host.stopping.clone();
    loop {
        let accepted = tokio::select! {
            accepted = listener.accept() => accepted,
            _ = async { let _ = stopping.wait_for(|stopping| *stopping).await; } => return listener,
        };
        match accepted {
            Ok((rx, tx)) => {
                tracing::info!(via = "local socket", device = CLI_DEVICE_ID, "connection opened");
                let served = conn::serve(rx, tx, "local socket".to_string(), Via::Local, host.clone());
                tokio::spawn(async move {
                    served.await;
                    tracing::info!(via = "local socket", device = CLI_DEVICE_ID, "connection closed");
                });
            }
            Err(error) => {
                tracing::warn!(%error, "the local socket did not take a connection");
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
        }
    }
}

/// One project of kind `FOLDER`, its workspace and a chat, as the test
/// support of part 4 makes them. Gives the chat ID.
async fn setup_chat(engine: &bastion_work::engine::Engine, paths: &Paths, home: &Path) -> Result<String, String> {
    let folder = home.join("Code").join("bastion-p7");
    let make_folder = folder.clone();
    blocking(move || {
        std::fs::create_dir_all(&make_folder).map_err(|error| format!("the project folder {}: {error}", make_folder.display()))?;
        std::fs::write(make_folder.join("notes.txt"), "plain\n").map_err(|error| format!("the project file: {error}"))
    })
    .await?;

    let caller = Caller {
        device_id: CLI_DEVICE_ID.to_string(),
        local: true,
        connection: 0,
        peer_pid: None,
    };
    // A start after the first one finds the project already there.
    let find_paths = paths.clone();
    let find_folder = folder.clone();
    let project_id = blocking(move || -> Result<Option<String>, String> {
        let store = bastion_store::Store::open_read_only(&find_paths.store()).map_err(|error| error.to_string())?;
        let resolved =
            std::fs::canonicalize(&find_folder).map_err(|error| format!("the project folder {}: {error}", find_folder.display()))?;
        let known = store
            .projects()
            .map_err(|error| error.to_string())?
            .into_iter()
            .find(|project| std::path::Path::new(&project.main_path) == resolved);
        Ok(known.map(|project| project.project_id))
    })
    .await?;
    let project_id = match project_id {
        Some(project_id) => project_id,
        None => {
            let token = folder_token(engine, &caller, home, &folder).await?;
            match command(
                engine,
                &caller,
                Body::OpenProject(pb::OpenProject {
                    folder_token: token,
                    organization_id: String::new(),
                }),
            )
            .await?
            {
                Outcome::Project(project) => project.project_id,
                other => return Err(format!("open_project answered {other:?}")),
            }
        }
    };
    // One chat, kept across a start: the stand-in is the same each time.
    let read_paths = paths.clone();
    let existing = blocking(move || -> Result<(String, Option<String>), String> {
        let store = bastion_store::Store::open_read_only(&read_paths.store()).map_err(|error| error.to_string())?;
        let workspace_id = store
            .workspaces_of(&project_id)
            .map_err(|error| error.to_string())?
            .into_iter()
            .next()
            .map(|workspace| workspace.workspace_id)
            .ok_or("the project has no workspace")?;
        let chat = store
            .chats_of(&workspace_id)
            .map_err(|error| error.to_string())?
            .into_iter()
            .next()
            .map(|chat| chat.chat_id);
        Ok((workspace_id, chat))
    })
    .await?;
    let (workspace_id, chat) = existing;
    if let Some(chat) = chat {
        return Ok(chat);
    }
    match command(
        engine,
        &caller,
        Body::CreateChat(pb::CreateChat {
            workspace_id,
            account: String::new(),
            model: String::new(),
            effort: String::new(),
            agent: String::new(),
        }),
    )
    .await?
    {
        Outcome::Chat(chat) => Ok(chat.chat_id),
        other => Err(format!("create_chat answered {other:?}")),
    }
}

/// The folder token of `folder`, walked from the home folder of the engine
/// (as the folder picker does).
async fn folder_token(engine: &bastion_work::engine::Engine, caller: &Caller, home: &Path, folder: &Path) -> Result<String, String> {
    let relative = folder
        .strip_prefix(home)
        .map_err(|_| format!("{} is not under {}", folder.display(), home.display()))?;
    let mut token = String::new();
    for part in relative.components() {
        let Component::Normal(name) = part else { continue };
        let name = name.to_string_lossy().into_owned();
        let list = match command(
            engine,
            caller,
            Body::ListFolder(pb::ListFolder {
                folder_token: token.clone(),
            }),
        )
        .await?
        {
            Outcome::Folder(list) => list,
            other => return Err(format!("list_folder answered {other:?}")),
        };
        token = list
            .entries
            .iter()
            .find(|entry| entry.name == name)
            .map(|entry| entry.folder_token.clone())
            .ok_or_else(|| format!("no folder {name}"))?;
    }
    Ok(token)
}

/// Runs one command on the engine, as the tool on the local socket does.
async fn command(engine: &bastion_work::engine::Engine, caller: &Caller, body: Body) -> Result<Outcome, String> {
    let result = engine
        .execute_from(
            pb::Command {
                command_id: new_id(),
                body: Some(body),
            },
            caller,
        )
        .await;
    match result.result {
        Some(Outcome::Error(error)) => Err(error.message),
        Some(outcome) => Ok(outcome),
        None => Err("a result with no body".to_string()),
    }
}

/// A path as one word of a `/bin/sh` command line: quoted only when it needs
/// it, so a plain root stays as the card shows it.
fn shell_word(text: &str) -> String {
    let safe = text
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '/' | '.' | '_' | '-' | '+'));
    if safe && !text.is_empty() {
        text.to_string()
    } else {
        format!("'{}'", text.replace('\'', "'\\''"))
    }
}

/// Writes `<root>/claude` and `<root>/state/settings.json` (16.1).
fn write_claude(paths: &Paths, approval_delay_ms: u64) -> Result<(), String> {
    let here = env!("CARGO_MANIFEST_DIR");
    let script = Path::new(here).join("examples/p7_claude.py");
    let claude = paths.root().join("claude");
    let text = format!(
        "#!/bin/sh\nBASTION_P7_APPROVAL_DELAY_MS='{approval_delay_ms}' exec python3 {} \"$@\"\n",
        shell_word(&script.display().to_string())
    );
    std::fs::write(&claude, text).map_err(|error| format!("the stand-in {}: {error}", claude.display()))?;
    std::fs::set_permissions(&claude, std::fs::Permissions::from_mode(0o755))
        .map_err(|error| format!("the mode of {}: {error}", claude.display()))?;
    let settings = serde_json::json!({ "claude_path": claude });
    std::fs::write(paths.settings_file(), settings.to_string())
        .map_err(|error| format!("the settings {}: {error}", paths.settings_file().display()))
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

/// The token of the device `cli`, as `bastiond` makes it.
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

/// The log goes to standard error, so the lines of standard output are the
/// contract's: the loopback note, the address, the chat ID and the pairing
/// line. A connection that opens or closes prints a line of the log with its
/// device ID where the engine gives it (16.1). `BASTION_LOG` sets the level.
fn start_log() {
    let filter = tracing_subscriber::EnvFilter::try_from_env("BASTION_LOG").unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info"));
    let _ = tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_ansi(false)
        .with_writer(std::io::stderr)
        .try_init();
}
