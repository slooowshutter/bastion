//! Tests of card E30 (lead), the session half: a terminal that is detached
//! by one session and adopted by the next. CONTRACTS-2.md sections 8.3 and
//! 8.4. Here the test holds the PTY master, as the Keeper does.

mod common;

use std::time::Duration;

use bastion_term::procinfo;
use bastion_term::pty::ExitStatus;
use bastion_term::session::{State, TerminalSession};
use common::{PATIENCE, log_text, options, sh, wait_exited, wait_for};

/// A shell that prints 1, 2, 3, ... until the file `stop` is in `dir`, then
/// "END <n>", and then stays.
fn counter(dir: &std::path::Path) -> String {
    format!(
        "i=0; while [ ! -e '{0}/stop' ]; do i=$((i+1)); echo $i; done; echo END $i; exec sleep 1000",
        dir.display()
    )
}

/// The lines must be 1, 2, ... n and then "END n": no byte lost, none twice.
fn check_count(text: &str) -> u64 {
    let mut expected = 0u64;
    let mut ended = false;
    for line in text.lines() {
        assert!(!ended, "text after the end: {line:?}");
        if line == format!("END {expected}") {
            ended = true;
            continue;
        }
        expected += 1;
        assert_eq!(line, expected.to_string(), "line {expected} of the log");
    }
    assert!(ended, "no END line after {expected}");
    expected
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_a_detached_terminal_goes_on_in_the_next_session_with_no_lost_byte() {
    let dir = tempfile::tempdir().expect("temp dir");
    let log = dir.path().join("log");
    let mut session = TerminalSession::start(sh(&counter(dir.path())), &log, None, options())
        .await
        .expect("start");
    let process = session.process();
    let epoch = session.status().borrow().epoch;
    // What the Keeper holds.
    let kept = session.master().expect("a duplicate of the master");
    wait_for(&session, "\n50\r\n").await;

    // Ten planned stops in a row, while the shell prints at full speed.
    for round in 0..10 {
        session.detach().await;
        assert_eq!(
            procinfo::start_time(process.pid).ok(),
            Some(process.start_time),
            "round {round}: the shell got a signal"
        );
        drop(session);
        tokio::time::sleep(Duration::from_millis(30)).await;
        let master = kept.try_clone().expect("take");
        session = TerminalSession::adopt(master, process, 80, 24, &log, options())
            .await
            .expect("adopt");
        assert_eq!(
            session.status().borrow().epoch,
            epoch,
            "round {round}: a planned stop keeps the epoch"
        );
        assert_eq!(session.status().borrow().state, State::Running);
        let before = session.log().end();
        tokio::time::timeout(PATIENCE, session.end().wait_for(|end| *end > before + 200))
            .await
            .expect("the adopted terminal prints on")
            .expect("the end channel");
    }

    std::fs::write(dir.path().join("stop"), "").expect("stop");
    let text = wait_for(&session, "END ").await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    let text = if text.ends_with('\n') { text } else { log_text(&session) };
    let lines = check_count(&text.replace('\r', ""));
    assert!(lines > 1_000, "only {lines} lines: the shell did not print through the stops");

    // An adopted terminal takes input and a new size, and it stops like any other.
    session.resize(100, 30).await.expect("resize");
    assert_eq!(
        session.stop().await,
        ExitStatus::Unknown,
        "the engine is not the parent: no exit status"
    );
    assert_ne!(
        procinfo::start_time(process.pid).ok(),
        Some(process.start_time),
        "the stop sequence ended the shell"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_an_adopted_shell_that_ends_is_seen_with_the_status_unknown() {
    let dir = tempfile::tempdir().expect("temp dir");
    let log = dir.path().join("log");
    let session = TerminalSession::start(sh("echo ready; read line; echo got $line; exit 7"), &log, None, options())
        .await
        .expect("start");
    let process = session.process();
    let kept = session.master().expect("a duplicate of the master");
    wait_for(&session, "ready").await;
    session.detach().await;
    drop(session);

    let session = TerminalSession::adopt(kept.try_clone().expect("take"), process, 80, 24, &log, options())
        .await
        .expect("adopt");
    let epoch = session.status().borrow().epoch;
    session.input(epoch, b"hello\n").await.expect("input reaches the adopted shell");
    wait_for(&session, "got hello").await;
    wait_exited(&session).await;
    assert_eq!(session.status().borrow().exit, Some(ExitStatus::Unknown));
    // The history from before the stop is in the same log.
    assert!(log_text(&session).contains("ready"));
}

#[tokio::test(flavor = "multi_thread")]
async fn e30_a_descriptor_that_is_not_a_terminal_is_refused() {
    let dir = tempfile::tempdir().expect("temp dir");
    let file = std::fs::File::create(dir.path().join("plain")).expect("a file");
    let process = bastion_term::pty::ProcessIdentity {
        pid: std::process::id(),
        start_time: 1,
    };
    let error = TerminalSession::adopt(file.into(), process, 80, 24, &dir.path().join("log"), options())
        .await
        .err()
        .expect("refused");
    assert!(error.message.contains("not a terminal"), "{}", error.message);
}
