//! Acceptance tests of card E10: the registry, the commands, the `host`
//! stream and the state file. CONTRACTS.md sections 6.4, 7.1 and 8.
//! Every test starts real shells.

use std::time::Duration;

use bastion_core::Paths;
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_term::registry::{HostSubscription, Registry, RegistryOptions};
use prost::Message;

const PATIENCE: Duration = Duration::from_secs(30);

fn options(root: &std::path::Path) -> RegistryOptions {
    let mut options = RegistryOptions::new(Paths::new(root));
    options.shell = vec!["/bin/sh".into()];
    options.session.step_wait = Duration::from_millis(300);
    options
}

fn command(body: Body) -> pb::Command {
    pb::Command {
        command_id: new_id(),
        body: Some(body),
    }
}

fn open(folder: &str) -> Body {
    Body::OpenTerminal(pb::OpenTerminal {
        folder: folder.into(),
        cols: 100,
        rows: 30,
        ..Default::default()
    })
}

fn terminal_of(result: &pb::CommandResult) -> pb::TerminalInfo {
    match &result.result {
        Some(Outcome::Terminal(info)) => info.clone(),
        other => panic!("not a terminal result: {other:?}"),
    }
}

fn error_of(result: &pb::CommandResult) -> pb::ErrorCode {
    match &result.result {
        Some(Outcome::Error(error)) => pb::ErrorCode::try_from(error.code).expect("a known code"),
        other => panic!("not an error: {other:?}"),
    }
}

fn list(result: &pb::CommandResult) -> Vec<pb::TerminalInfo> {
    match &result.result {
        Some(Outcome::Terminals(list)) => list.terminals.clone(),
        other => panic!("not a list: {other:?}"),
    }
}

async fn next_event(subscription: &mut HostSubscription) -> (u64, Event) {
    tokio::time::timeout(PATIENCE, subscription.events.recv())
        .await
        .expect("no host event in time")
        .expect("the event channel closed")
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_open_list_resize_close() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    assert!(is_valid_id(&registry.host_id()));

    let opened = registry.execute(command(open(dir.path().to_str().expect("utf-8")))).await;
    let info = terminal_of(&opened);
    assert!(is_valid_id(&info.terminal_id));
    assert_eq!(info.state, pb::TerminalState::Running as i32);
    assert_eq!((info.cols, info.rows, info.epoch, info.restarts), (100, 30, 1, 0));
    assert_eq!(
        info.folder,
        dir.path().to_str().expect("utf-8"),
        "the folder is kept as it was given"
    );
    assert!(info.created_ms > 1_700_000_000_000);
    assert!(registry.session(&info.terminal_id).is_some());
    assert!(
        dir.path().join("state/terminals").join(&info.terminal_id).join("meta").exists(),
        "the log is in the folder of CONTRACTS.md section 9"
    );

    let listed = list(&registry.execute(command(Body::ListTerminals(pb::ListTerminals {}))).await);
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].terminal_id, info.terminal_id);

    let resized = terminal_of(
        &registry
            .execute(command(Body::ResizeTerminal(pb::ResizeTerminal {
                terminal_id: info.terminal_id.clone(),
                cols: 132,
                rows: 43,
            })))
            .await,
    );
    assert_eq!((resized.cols, resized.rows), (132, 43));

    let closed = registry
        .execute(command(Body::CloseTerminal(pb::CloseTerminal {
            terminal_id: info.terminal_id.clone(),
        })))
        .await;
    assert!(matches!(closed.result, Some(Outcome::Done(_))), "{closed:?}");
    assert!(registry.session(&info.terminal_id).is_none());
    assert!(list(&registry.execute(command(Body::ListTerminals(pb::ListTerminals {}))).await).is_empty());
    assert!(
        dir.path().join("state/terminals").join(&info.terminal_id).join("meta").exists(),
        "close keeps the log on disk"
    );
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_a_repeated_command_id_returns_the_first_result() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    let first = command(open(""));
    let again = first.clone();

    let one = registry.execute(first).await;
    let two = registry.execute(again.clone()).await;
    assert_eq!(one, two, "the same ID gives the same result");
    assert_eq!(
        list(&registry.execute(command(Body::ListTerminals(pb::ListTerminals {}))).await).len(),
        1,
        "and starts no second terminal"
    );

    // The same ID with another body still returns the first result.
    let other = pb::Command {
        command_id: again.command_id.clone(),
        body: Some(Body::ListTerminals(pb::ListTerminals {})),
    };
    assert_eq!(registry.execute(other).await, one);

    // An error is stored too.
    let bad = command(Body::CloseTerminal(pb::CloseTerminal { terminal_id: new_id() }));
    let refused = registry.execute(bad.clone()).await;
    assert_eq!(error_of(&refused), pb::ErrorCode::NotFound);
    assert_eq!(registry.execute(bad).await, refused);
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_errors_of_the_commands() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    let unknown = new_id();

    let cases: Vec<(Body, pb::ErrorCode)> = vec![
        (
            Body::OpenTerminal(pb::OpenTerminal {
                folder: String::new(),
                cols: 1,
                rows: 24,
                ..Default::default()
            }),
            pb::ErrorCode::InvalidArgument,
        ),
        (
            Body::OpenTerminal(pb::OpenTerminal {
                folder: String::new(),
                cols: 80,
                rows: 1_001,
                ..Default::default()
            }),
            pb::ErrorCode::InvalidArgument,
        ),
        (
            Body::OpenTerminal(pb::OpenTerminal {
                folder: String::new(),
                cols: 80,
                rows: 0,
                ..Default::default()
            }),
            pb::ErrorCode::InvalidArgument,
        ),
        (
            Body::OpenTerminal(pb::OpenTerminal {
                folder: "relative/folder".into(),
                cols: 80,
                rows: 24,
                ..Default::default()
            }),
            pb::ErrorCode::InvalidArgument,
        ),
        (
            Body::OpenTerminal(pb::OpenTerminal {
                folder: "/nonexistent/bastion-nope".into(),
                cols: 80,
                rows: 24,
                ..Default::default()
            }),
            pb::ErrorCode::NotFound,
        ),
        (
            Body::OpenTerminal(pb::OpenTerminal {
                folder: "~/bastion-no-such-folder-in-home".into(),
                cols: 80,
                rows: 24,
                ..Default::default()
            }),
            pb::ErrorCode::NotFound,
        ),
        (
            Body::ResizeTerminal(pb::ResizeTerminal {
                terminal_id: unknown.clone(),
                cols: 80,
                rows: 24,
            }),
            pb::ErrorCode::NotFound,
        ),
        (
            Body::CloseTerminal(pb::CloseTerminal { terminal_id: unknown }),
            pb::ErrorCode::NotFound,
        ),
    ];
    for (body, expected) in cases {
        let result = registry.execute(command(body.clone())).await;
        assert_eq!(error_of(&result), expected, "{body:?}");
    }

    // No body, and an ID that is not valid.
    let id = new_id();
    let no_body = registry
        .execute(pb::Command {
            command_id: id.clone(),
            body: None,
        })
        .await;
    assert_eq!(error_of(&no_body), pb::ErrorCode::InvalidArgument);
    assert_eq!(no_body.command_id, id, "the result carries the ID of the command");
    let bad_id = registry
        .execute(pb::Command {
            command_id: "not-an-id".into(),
            body: Some(open("")),
        })
        .await;
    assert_eq!(error_of(&bad_id), pb::ErrorCode::InvalidArgument);
    assert!(
        list(&registry.execute(command(Body::ListTerminals(pb::ListTerminals {}))).await).is_empty(),
        "a refused open starts nothing"
    );

    // A resize outside the limits of a terminal that exists.
    let info = terminal_of(&registry.execute(command(open(""))).await);
    let too_big = Body::ResizeTerminal(pb::ResizeTerminal {
        terminal_id: info.terminal_id.clone(),
        cols: 1_001,
        rows: 24,
    });
    assert_eq!(error_of(&registry.execute(command(too_big)).await), pb::ErrorCode::InvalidArgument);
    // The sizes at the limits are fine.
    for (cols, rows) in [(2, 2), (1_000, 1_000)] {
        let edge = Body::ResizeTerminal(pb::ResizeTerminal {
            terminal_id: info.terminal_id.clone(),
            cols,
            rows,
        });
        assert_eq!(terminal_of(&registry.execute(command(edge)).await).cols, cols);
    }
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_open_with_no_size_and_no_folder_uses_the_defaults() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    let info = terminal_of(&registry.execute(command(Body::OpenTerminal(pb::OpenTerminal::default()))).await);
    assert_eq!((info.cols, info.rows), (80, 24));
    assert_eq!(info.folder, "");
    let home = terminal_of(&registry.execute(command(open("~"))).await);
    assert_eq!(home.folder, "~", "a folder with ~ is kept as it was given");
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_host_stream_snapshot_then_events() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    let first = terminal_of(&registry.execute(command(open(""))).await);

    let mut subscription = registry.subscribe_host();
    assert_eq!(subscription.epoch, 1, "the epoch of the host stream is the start count");
    assert_eq!(subscription.snapshot.terminals.len(), 1);
    assert_eq!(subscription.snapshot.terminals[0].terminal_id, first.terminal_id);
    let mut seq = subscription.seq;

    let second = terminal_of(&registry.execute(command(open(""))).await);
    loop {
        let (number, event) = next_event(&mut subscription).await;
        assert_eq!(number, seq + 1, "sequence numbers grow by 1");
        seq = number;
        if let Event::TerminalUpserted(info) = event
            && info.terminal_id == second.terminal_id
            && info.state == pb::TerminalState::Running as i32
        {
            break;
        }
    }

    let resize = Body::ResizeTerminal(pb::ResizeTerminal {
        terminal_id: second.terminal_id.clone(),
        cols: 90,
        rows: 33,
    });
    registry.execute(command(resize)).await;
    loop {
        let (number, event) = next_event(&mut subscription).await;
        assert_eq!(number, seq + 1);
        seq = number;
        if matches!(&event, Event::TerminalUpserted(info) if info.terminal_id == second.terminal_id && info.cols == 90 && info.rows == 33) {
            break;
        }
    }

    registry
        .execute(command(Body::CloseTerminal(pb::CloseTerminal {
            terminal_id: first.terminal_id.clone(),
        })))
        .await;
    loop {
        let (number, event) = next_event(&mut subscription).await;
        assert_eq!(number, seq + 1);
        seq = number;
        if matches!(&event, Event::TerminalRemoved(removed) if removed.terminal_id == first.terminal_id) {
            break;
        }
    }

    // A later subscriber starts from a snapshot with the current number.
    let late = registry.subscribe_host();
    assert!(late.seq >= seq);
    assert_eq!(late.snapshot.terminals.len(), 1);
    assert_eq!(late.snapshot.terminals[0].terminal_id, second.terminal_id);
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_the_snapshot_is_in_the_order_of_creation() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    let mut ids = Vec::new();
    for _ in 0..3 {
        ids.push(terminal_of(&registry.execute(command(open(""))).await).terminal_id);
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    let snapshot: Vec<String> = registry
        .subscribe_host()
        .snapshot
        .terminals
        .into_iter()
        .map(|t| t.terminal_id)
        .collect();
    assert_eq!(snapshot, ids);
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_an_exit_shows_on_the_host_stream() {
    let dir = tempfile::tempdir().expect("temp dir");
    let registry = Registry::load(options(dir.path())).await.expect("load");
    let info = terminal_of(&registry.execute(command(open(""))).await);
    let mut subscription = registry.subscribe_host();
    let session = registry.session(&info.terminal_id).expect("session");
    session.input(info.epoch, b"exit 4\n").await.expect("input");
    loop {
        let (_, event) = next_event(&mut subscription).await;
        if let Event::TerminalUpserted(now) = event
            && now.terminal_id == info.terminal_id
            && now.state == pb::TerminalState::Exited as i32
        {
            assert_eq!(now.exit.and_then(|e| e.how), Some(pb::exit_status::How::Code(4)));
            break;
        }
    }
    // An ended terminal stays in the list until it is closed, and refuses a resize.
    assert_eq!(
        list(&registry.execute(command(Body::ListTerminals(pb::ListTerminals {}))).await).len(),
        1
    );
    let resize = Body::ResizeTerminal(pb::ResizeTerminal {
        terminal_id: info.terminal_id.clone(),
        cols: 90,
        rows: 33,
    });
    assert_eq!(error_of(&registry.execute(command(resize)).await), pb::ErrorCode::TerminalExited);
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_a_restart_reads_the_state_file() {
    let dir = tempfile::tempdir().expect("temp dir");
    let open_command = command(open(""));
    let (host_id, running, ended, stored);
    {
        let registry = Registry::load(options(dir.path())).await.expect("load");
        host_id = registry.host_id();
        stored = registry.execute(open_command.clone()).await;
        running = terminal_of(&stored);
        ended = terminal_of(&registry.execute(command(open(""))).await);
        // The second terminal ends by itself.
        let mut subscription = registry.subscribe_host();
        registry
            .session(&ended.terminal_id)
            .expect("session")
            .input(ended.epoch, b"exit 0\n")
            .await
            .expect("input");
        loop {
            let (_, event) = next_event(&mut subscription).await;
            if matches!(&event, Event::TerminalUpserted(now) if now.terminal_id == ended.terminal_id && now.state == pb::TerminalState::Exited as i32)
            {
                break;
            }
        }
        registry.shutdown().await;
    }

    // The state file has the form of CONTRACTS.md section 8.3.
    let state: serde_json::Value =
        serde_json::from_slice(&std::fs::read(dir.path().join("state/engine.json")).expect("the state file")).expect("JSON");
    assert_eq!(state["version"], 1);
    assert_eq!(state["host_id"], host_id.as_str());
    assert_eq!(state["starts"], 1);
    assert!(
        state["terminals"]
            .as_array()
            .expect("terminals")
            .iter()
            .any(|t| t["terminal_id"] == running.terminal_id.as_str() && t["state"] == "running")
    );

    let registry = Registry::load(options(dir.path())).await.expect("load again");
    assert_eq!(registry.host_id(), host_id, "the host ID is made once");
    let subscription = registry.subscribe_host();
    assert_eq!(subscription.epoch, 2, "the start count grew");
    assert_eq!(subscription.snapshot.terminals.len(), 1, "the terminal that had ended is removed");
    let again = &subscription.snapshot.terminals[0];
    assert_eq!(again.terminal_id, running.terminal_id, "the running terminal keeps its ID");
    assert_eq!(again.state, pb::TerminalState::Running as i32, "and has a new shell");
    assert_eq!(again.restarts, 1);
    assert_eq!(again.epoch, 2, "a new process is a new epoch");
    assert_eq!((again.cols, again.rows), (100, 30));
    assert_eq!(again.created_ms, running.created_ms);

    // A stored result outlives the restart.
    assert_eq!(registry.execute(open_command).await, stored);
    assert_eq!(
        registry.subscribe_host().snapshot.terminals.len(),
        1,
        "the repeated open started nothing"
    );
    registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e10_old_results_are_dropped_and_a_bad_state_file_stops_the_load() {
    let dir = tempfile::tempdir().expect("temp dir");
    let state_file = dir.path().join("state/engine.json");
    std::fs::create_dir_all(state_file.parent().expect("parent")).expect("mkdir");
    let old_id = new_id();
    let fresh_id = new_id();
    let done = pb::CommandResult {
        command_id: old_id.clone(),
        result: Some(Outcome::Done(pb::Done {})),
    };
    let fresh = pb::CommandResult {
        command_id: fresh_id.clone(),
        result: Some(Outcome::Done(pb::Done {})),
    };
    let now_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("clock")
        .as_millis() as u64;
    let eight_days_ms = 8 * 24 * 60 * 60 * 1000;
    let b64 = |bytes: Vec<u8>| -> String {
        // Standard base64 with padding, written out here so the test needs no extra crate.
        const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = String::new();
        for chunk in bytes.chunks(3) {
            let n = u32::from(chunk[0]) << 16 | u32::from(*chunk.get(1).unwrap_or(&0)) << 8 | u32::from(*chunk.get(2).unwrap_or(&0));
            out.push(TABLE[(n >> 18) as usize & 63] as char);
            out.push(TABLE[(n >> 12) as usize & 63] as char);
            out.push(if chunk.len() > 1 {
                TABLE[(n >> 6) as usize & 63] as char
            } else {
                '='
            });
            out.push(if chunk.len() > 2 { TABLE[n as usize & 63] as char } else { '=' });
        }
        out
    };
    let state = serde_json::json!({
        "version": 1,
        "host_id": new_id(),
        "starts": 4,
        "terminals": [],
        "results": [
            { "command_id": old_id, "at_ms": now_ms - eight_days_ms, "result": b64(done.encode_to_vec()) },
            { "command_id": fresh_id, "at_ms": now_ms - 1000, "result": b64(fresh.encode_to_vec()) },
        ],
    });
    std::fs::write(&state_file, serde_json::to_vec_pretty(&state).expect("JSON")).expect("write");

    let registry = Registry::load(options(dir.path())).await.expect("load");
    assert_eq!(registry.subscribe_host().epoch, 5);
    // The fresh result is returned as it was stored. The old one is gone, so its ID runs as a new command.
    let reuse_fresh = pb::Command {
        command_id: fresh_id,
        body: Some(Body::ListTerminals(pb::ListTerminals {})),
    };
    assert_eq!(registry.execute(reuse_fresh).await, fresh);
    let reuse_old = pb::Command {
        command_id: old_id,
        body: Some(Body::ListTerminals(pb::ListTerminals {})),
    };
    assert!(matches!(registry.execute(reuse_old).await.result, Some(Outcome::Terminals(_))));
    registry.shutdown().await;

    std::fs::write(&state_file, b"{ this is not JSON").expect("write");
    assert!(
        Registry::load(options(dir.path())).await.is_err(),
        "a state file that does not parse is an error"
    );
    assert_eq!(
        std::fs::read(&state_file).expect("read"),
        b"{ this is not JSON",
        "and it is never replaced"
    );
}

/// A close runs the stop sequence, which takes seconds for a process that
/// ignores the signals. The other commands of the engine do not wait for it.
#[tokio::test(flavor = "multi_thread")]
async fn e10_other_commands_do_not_wait_for_a_close() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut options = options(dir.path());
    // A shell that ignores every signal but the last one: two full waits.
    options.shell = vec![
        "/bin/sh".into(),
        "-c".into(),
        "trap '' INT TERM HUP; while :; do sleep 0.1; done".into(),
    ];
    options.session.step_wait = Duration::from_secs(1);
    let registry = Registry::load(options).await.expect("load");
    let stubborn = terminal_of(&registry.execute(command(open("/tmp"))).await);
    let other = terminal_of(&registry.execute(command(open("/tmp"))).await);

    let closing = {
        let (registry, id) = (registry.clone(), stubborn.terminal_id.clone());
        tokio::spawn(async move {
            let started = std::time::Instant::now();
            let result = registry
                .execute(command(Body::CloseTerminal(pb::CloseTerminal { terminal_id: id })))
                .await;
            (result, started.elapsed())
        })
    };
    tokio::time::sleep(Duration::from_millis(200)).await;
    let started = std::time::Instant::now();
    let listed = list(&registry.execute(command(Body::ListTerminals(pb::ListTerminals {}))).await);
    let resized = registry
        .execute(command(Body::ResizeTerminal(pb::ResizeTerminal {
            terminal_id: other.terminal_id.clone(),
            cols: 90,
            rows: 20,
        })))
        .await;
    let waited = started.elapsed();
    assert!(matches!(resized.result, Some(Outcome::Terminal(_))), "{resized:?}");
    assert_eq!(listed.len(), 2, "the terminal that closes is still in the list until it is gone");
    assert!(
        waited < Duration::from_millis(700),
        "a list and a resize waited {waited:?} for the close of another terminal"
    );

    let (result, took) = tokio::time::timeout(PATIENCE, closing)
        .await
        .expect("the close ends")
        .expect("no panic");
    assert!(matches!(result.result, Some(Outcome::Done(_))), "{result:?}");
    assert!(took >= Duration::from_secs(2), "the stubborn shell got both waits: {took:?}");
    registry.shutdown().await;
}

/// The planned stop ends every terminal at the same time.
#[tokio::test(flavor = "multi_thread")]
async fn e10_shutdown_stops_the_terminals_at_the_same_time() {
    let dir = tempfile::tempdir().expect("temp dir");
    let mut options = options(dir.path());
    options.shell = vec![
        "/bin/sh".into(),
        "-c".into(),
        "trap '' INT TERM HUP; while :; do sleep 0.1; done".into(),
    ];
    options.session.step_wait = Duration::from_secs(2);
    let registry = Registry::load(options).await.expect("load");
    for _ in 0..6 {
        terminal_of(&registry.execute(command(open("/tmp"))).await);
    }
    let started = std::time::Instant::now();
    tokio::time::timeout(PATIENCE, registry.shutdown())
        .await
        .expect("the shutdown ends");
    let took = started.elapsed();
    // One stop sequence is two waits of 2 seconds here. Six in a row are 24
    // seconds. A busy Mac adds some to one sequence: 9 seconds, seen on 22 Dec.
    assert!(took < Duration::from_secs(20), "six terminals took {took:?} to stop");

    // The state file still names them as running: they come back at the next start.
    let state: serde_json::Value =
        serde_json::from_slice(&std::fs::read(Paths::new(dir.path()).state_file()).expect("state file")).expect("JSON");
    let running = state["terminals"]
        .as_array()
        .expect("terminals")
        .iter()
        .filter(|t| t["state"] == "running")
        .count();
    assert_eq!(running, 6);
}
