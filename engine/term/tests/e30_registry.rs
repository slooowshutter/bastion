//! Tests of card E30 (lead), the registry half: terminals in the store, and
//! their adoption through the Keeper at a start of the engine.
//! CONTRACTS-2.md sections 2, 8.3 and 8.4. The Keeper runs in the process of
//! the test. The restarts with `kill -9` are in `engine/cli/tests/e30_engine.rs`.

use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_core::Paths;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{SharedStore, Store};
use bastion_term::keeper::{KeeperClient, serve};
use bastion_term::procinfo;
use bastion_term::registry::{OpenSpec, Registry, RegistryOptions};

const PATIENCE: Duration = Duration::from_secs(30);

struct World {
    dir: tempfile::TempDir,
    store: SharedStore,
    keeper_socket: PathBuf,
    stop_keeper: Option<tokio::sync::oneshot::Sender<()>>,
}

impl World {
    /// A root in a short folder, a store, and a Keeper in this process.
    fn new() -> World {
        let dir = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
        std::fs::create_dir_all(dir.path().join("state")).expect("state");
        let store = Store::open(&Paths::new(dir.path()).store(), 1_000).expect("store");
        let mut world = World {
            keeper_socket: dir.path().join("state/keeper.sock"),
            store: Arc::new(Mutex::new(store)),
            dir,
            stop_keeper: None,
        };
        world.start_keeper();
        world
    }

    fn start_keeper(&mut self) {
        let _ = std::fs::remove_file(&self.keeper_socket);
        let listener = tokio::net::UnixListener::bind(&self.keeper_socket).expect("bind");
        let (stop, stopped) = tokio::sync::oneshot::channel::<()>();
        tokio::spawn(serve(listener, async {
            let _ = stopped.await;
        }));
        self.stop_keeper = Some(stop);
    }

    fn options(&self, with_keeper: bool) -> RegistryOptions {
        let mut options = RegistryOptions::new(Paths::new(self.dir.path()));
        options.shell = vec!["/bin/sh".into()];
        options.session.step_wait = Duration::from_millis(300);
        options.store = Some(self.store.clone());
        options.keeper_socket = with_keeper.then(|| self.keeper_socket.clone());
        options
    }

    async fn held(&self) -> Vec<String> {
        KeeperClient::connect(&self.keeper_socket)
            .await
            .expect("the Keeper")
            .list()
            .await
            .expect("list")
    }
}

async fn open(registry: &Registry) -> pb::TerminalInfo {
    let result = registry
        .execute(pb::Command {
            command_id: new_id(),
            body: Some(Body::OpenTerminal(pb::OpenTerminal {
                folder: "/tmp".into(),
                cols: 100,
                rows: 30,
                ..Default::default()
            })),
        })
        .await;
    match result.result {
        Some(Outcome::Terminal(info)) => info,
        other => panic!("not a terminal: {other:?}"),
    }
}

async fn list(registry: &Registry) -> Vec<pb::TerminalInfo> {
    let result = registry
        .execute(pb::Command {
            command_id: new_id(),
            body: Some(Body::ListTerminals(pb::ListTerminals {})),
        })
        .await;
    match result.result {
        Some(Outcome::Terminals(list)) => list.terminals,
        other => panic!("not a list: {other:?}"),
    }
}

/// Types a line into the shell of a terminal.
async fn type_line(registry: &Registry, info: &pb::TerminalInfo, line: &str) {
    let session = registry.session(&info.terminal_id).expect("the session");
    let epoch = session.status().borrow().epoch;
    session.input(epoch, format!("{line}\n").as_bytes()).await.expect("input");
}

/// Waits until the log of a terminal holds `needle`. Returns the whole log.
async fn wait_for(registry: &Registry, terminal_id: &str, needle: &str) -> String {
    let session = registry.session(terminal_id).expect("the session");
    let reader = session.log();
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        let end = reader.end();
        let mut text = Vec::new();
        let mut at = 0;
        let mut buf = vec![0u8; 64 * 1024];
        while at < end {
            match reader.read(at, &mut buf) {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    text.extend_from_slice(&buf[..n]);
                    at += n as u64;
                }
            }
        }
        let text = String::from_utf8_lossy(&text).to_string();
        if text.contains(needle) {
            return text;
        }
        assert!(std::time::Instant::now() < deadline, "no {needle:?} in the log: {text:?}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

fn process_of(store: &SharedStore, terminal_id: &str) -> (u32, u64) {
    let rows = store.lock().expect("lock").terminals().expect("rows");
    let row = rows
        .iter()
        .find(|row| row.terminal_id == terminal_id)
        .expect("the row of the terminal");
    (row.pid, row.pid_start)
}

fn alive(process: (u32, u64)) -> bool {
    procinfo::start_time(process.0).ok() == Some(process.1)
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_a_planned_stop_keeps_the_shell_and_the_next_engine_goes_on_with_it() {
    let world = World::new();
    let registry = Registry::load(world.options(true)).await.expect("load");
    assert!(registry.has_keeper().await);
    let info = open(&registry).await;
    type_line(&registry, &info, "echo before-$((40+2)); MARK=kept").await;
    wait_for(&registry, &info.terminal_id, "before-42").await;
    let process = process_of(&world.store, &info.terminal_id);
    assert!(process.0 != 0 && alive(process), "the store has the process of the terminal");
    assert_eq!(world.held().await, std::slice::from_ref(&info.terminal_id));

    for round in 0..3 {
        // The planned stop of the first engine: no signal for the shell.
        let first = if round == 0 {
            registry.clone()
        } else {
            Registry::load(world.options(true)).await.expect("load")
        };
        first.shutdown().await;
        drop(first);
        assert!(alive(process), "round {round}: the shell ended with the engine");
    }

    let second = Registry::load(world.options(true)).await.expect("load again");
    let now = list(&second).await;
    assert_eq!(now.len(), 1);
    assert_eq!(now[0].terminal_id, info.terminal_id);
    assert_eq!(now[0].epoch, info.epoch, "a planned stop keeps the epoch");
    assert_eq!(now[0].restarts, 0, "nothing started again");
    assert_eq!(now[0].state, pb::TerminalState::Running as i32);
    assert_eq!((now[0].cols, now[0].rows), (100, 30));
    // The same shell: its variable is still there, and the history has no restart notice.
    type_line(&second, &now[0], "echo after-$MARK").await;
    let text = wait_for(&second, &info.terminal_id, "after-kept").await;
    assert!(
        text.contains("before-42") && !text.contains("host restarted") && !text.contains("engine restarted"),
        "{text}"
    );
    assert_eq!(process_of(&world.store, &info.terminal_id), process);

    // Closing it stops the shell and empties the Keeper.
    second
        .execute(pb::Command {
            command_id: new_id(),
            body: Some(Body::CloseTerminal(pb::CloseTerminal {
                terminal_id: info.terminal_id.clone(),
            })),
        })
        .await;
    assert!(!alive(process));
    assert!(
        world.held().await.is_empty(),
        "the Keeper holds nothing after the terminal is closed"
    );
    assert!(world.store.lock().expect("lock").terminals().expect("rows").is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_a_shell_that_ends_while_the_engine_is_down_shows_ended_with_status_unknown() {
    let world = World::new();
    let registry = Registry::load(world.options(true)).await.expect("load");
    let info = open(&registry).await;
    wait_for(&registry, &info.terminal_id, "").await;
    let process = process_of(&world.store, &info.terminal_id);
    registry.shutdown().await;
    drop(registry);
    assert!(alive(process));
    // The shell ends while no engine runs.
    assert!(
        std::process::Command::new("kill")
            .args(["-9", &process.0.to_string()])
            .status()
            .expect("kill")
            .success()
    );
    tokio::time::sleep(Duration::from_millis(300)).await;

    let second = Registry::load(world.options(true)).await.expect("load again");
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        let now = list(&second).await;
        assert_eq!(now.len(), 1, "the terminal is still in the list, so the owner sees that it ended");
        if now[0].state == pb::TerminalState::Exited as i32 {
            assert_eq!(
                now[0].exit.as_ref().and_then(|exit| exit.how.clone()),
                Some(pb::exit_status::How::Unknown(true))
            );
            break;
        }
        assert!(std::time::Instant::now() < deadline, "the terminal never showed as ended");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    // The Keeper lets go of it.
    let deadline = std::time::Instant::now() + PATIENCE;
    while !world.held().await.is_empty() {
        assert!(std::time::Instant::now() < deadline, "the Keeper still holds the ended terminal");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_without_a_keeper_a_start_gives_a_new_shell_as_in_part_1() {
    let world = World::new();
    let registry = Registry::load(world.options(false)).await.expect("load");
    assert!(!registry.has_keeper().await);
    let info = open(&registry).await;
    type_line(&registry, &info, "echo before-$((40+2))").await;
    wait_for(&registry, &info.terminal_id, "before-42").await;
    let process = process_of(&world.store, &info.terminal_id);
    registry.shutdown().await;
    drop(registry);
    assert!(!alive(process), "with no Keeper the planned stop ends the shell");

    let second = Registry::load(world.options(false)).await.expect("load again");
    let now = list(&second).await;
    assert_eq!(now.len(), 1);
    assert_eq!(now[0].restarts, 1);
    assert!(now[0].epoch > info.epoch, "a new shell is a new epoch");
    let text = wait_for(&second, &info.terminal_id, "host restarted").await;
    assert!(text.contains("before-42"));
    assert!(world.held().await.is_empty(), "nothing was ever put");
    second.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_the_state_file_of_part_1_moves_into_the_store_one_time() {
    let world = World::new();
    let paths = Paths::new(world.dir.path());
    // An engine of part 1: no store, the state file.
    let mut old = world.options(false);
    old.store = None;
    let registry = Registry::load(old).await.expect("load");
    let info = open(&registry).await;
    let host_id = registry.host_id();
    let stored = pb::Command {
        command_id: new_id(),
        body: Some(Body::OpenTerminal(pb::OpenTerminal {
            folder: "/no/such/folder".into(),
            cols: 80,
            rows: 24,
            ..Default::default()
        })),
    };
    let first_answer = registry.execute(stored.clone()).await;
    registry.shutdown().await;
    drop(registry);
    assert!(paths.state_file().exists());

    let second = Registry::load(world.options(false)).await.expect("load with a store");
    assert!(
        !paths.state_file().exists() && paths.state_file_moved().exists(),
        "the file is moved aside"
    );
    assert_eq!(second.host_id(), host_id, "the host keeps its ID");
    let now = list(&second).await;
    assert_eq!(now.len(), 1);
    assert_eq!((now[0].terminal_id.as_str(), now[0].restarts), (info.terminal_id.as_str(), 1));
    assert_eq!(
        second.execute(stored).await,
        first_answer,
        "a stored result of part 1 still answers"
    );
    {
        let store = world.store.lock().expect("lock");
        assert_eq!(store.engine_value("host_id").expect("read"), Some(host_id.clone()));
        assert_eq!(store.engine_value("starts").expect("read"), Some("2".to_string()));
    }
    second.shutdown().await;
    drop(second);

    // A third start never looks at a state file again, also when one is back.
    std::fs::write(paths.state_file(), b"{ not json").expect("write");
    let third = Registry::load(world.options(false)).await.expect("the store counts, not the file");
    assert_eq!(third.host_id(), host_id);
    third.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_what_the_keeper_holds_and_the_engine_does_not_know_is_dropped() {
    let world = World::new();
    let keeper = KeeperClient::connect(&world.keeper_socket).await.expect("connect");
    let (_ours, theirs) = std::os::unix::net::UnixStream::pair().expect("pair");
    use std::os::fd::AsFd;
    keeper.put("a-terminal-of-nobody", theirs.as_fd()).await.expect("put");
    let registry = Registry::load(world.options(true)).await.expect("load");
    assert!(
        world.held().await.is_empty(),
        "a leaked descriptor would use up the terminals of the whole Mac"
    );
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_a_keeper_that_comes_back_gets_every_terminal_again() {
    let mut world = World::new();
    let registry = Registry::load(world.options(true)).await.expect("load");
    let info = open(&registry).await;
    assert_eq!(world.held().await.len(), 1);
    // The Keeper dies. The shell lives: the engine still has the terminal.
    world.stop_keeper.take().expect("the stop").send(()).expect("stop");
    tokio::time::sleep(Duration::from_millis(200)).await;
    world.start_keeper();
    let deadline = std::time::Instant::now() + PATIENCE;
    loop {
        if world.held().await == std::slice::from_ref(&info.terminal_id) {
            break;
        }
        assert!(std::time::Instant::now() < deadline, "the new Keeper never got the terminal");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    // And a planned stop keeps the shell, as before.
    let process = process_of(&world.store, &info.terminal_id);
    registry.shutdown().await;
    assert!(alive(process));
    let _ = std::process::Command::new("kill").args(["-9", &process.0.to_string()]).status();
}

/// Found by the checker of part 2: `Registry::open`, the way of the engine
/// above the registry, started a terminal while the engine stopped.
#[tokio::test(flavor = "multi_thread")]
async fn e30_open_is_refused_while_the_engine_stops() {
    let world = World::new();
    let registry = Registry::load(world.options(false)).await.expect("load");
    registry.shutdown().await;
    let opened = registry
        .open(OpenSpec {
            cwd: "/tmp".into(),
            cols: 100,
            rows: 30,
            ..OpenSpec::default()
        })
        .await;
    assert_eq!(opened.expect_err("the engine stops").code, pb::ErrorCode::ShuttingDown);
    assert!(world.store.lock().expect("lock").terminals().expect("rows").is_empty());
}
