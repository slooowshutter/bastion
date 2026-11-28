//! Tests of card E6 (lead): the terminal session. CONTRACTS.md section 7.
//! Every test starts real processes.

mod common;

use std::time::{Duration, Instant};

use common::{PATIENCE, log_from, log_text, options, sh, start, wait_exited, wait_for};
use bastion_protocol::pb::ErrorCode;
use bastion_term::procinfo;
use bastion_term::pty::ExitStatus;
use bastion_term::screen::Screen;
use bastion_term::session::{State, TerminalSession};

#[tokio::test(flavor = "multi_thread")]
async fn e06_output_goes_to_the_log_and_the_end_moves() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("printf 'hello world'; read x", dir.path()).await;
    let status = session.status().borrow().clone();
    assert_eq!((status.state, status.epoch, status.cols, status.rows), (State::Running, 1, 80, 24));

    let mut end = session.end();
    tokio::time::timeout(PATIENCE, end.wait_for(|e| *e >= 11))
        .await
        .expect("the end moves")
        .expect("the end channel");
    assert_eq!(log_text(&session), "hello world");
    assert_eq!(session.log().epoch(), 1);
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_no_byte_is_sent_before_it_is_logged() {
    // A sender learns the end offset from `end()` and then reads the log.
    // So each end that is announced must be readable in the log, in full.
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start(
        "i=0; while [ $i -lt 3000 ]; do echo \"line $i of the output\"; i=$((i+1)); done; read x",
        dir.path(),
    )
    .await;
    let mut end = session.end();
    let mut at = 0u64;
    let mut seen = Vec::new();
    let deadline = Instant::now() + PATIENCE;
    while !String::from_utf8_lossy(&seen).contains("line 2999 of the output") {
        assert!(Instant::now() < deadline, "the output did not arrive");
        let announced = *end.borrow_and_update();
        assert!(session.log().end() >= announced, "an end was announced before the log held it");
        if announced > at {
            let bytes = log_from(&session, at);
            assert!(
                bytes.len() as u64 >= announced - at,
                "bytes up to {announced} were announced, the log gave fewer"
            );
            at += bytes.len() as u64;
            seen.extend(bytes);
        } else {
            let _ = tokio::time::timeout(Duration::from_millis(200), end.changed()).await;
        }
    }
    let text = String::from_utf8_lossy(&seen);
    for line in [0, 1, 1500, 2999] {
        assert!(text.contains(&format!("line {line} of the output\r\n")), "line {line} is missing");
    }
    assert_eq!(text.matches("of the output").count(), 3000, "no line is lost and none comes twice");
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_input_reaches_the_process_and_only_for_the_current_epoch() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("read line; echo got:$line; read more", dir.path()).await;
    let epoch = session.status().borrow().epoch;

    let stale = session.input(epoch + 1, b"wrong\n").await.expect_err("input for another epoch");
    assert_eq!(stale.code, ErrorCode::StaleEpoch);
    session.input(epoch, b"ping\n").await.expect("input");
    let text = wait_for(&session, "got:ping").await;
    assert!(!text.contains("wrong"), "input of a stale epoch reached the process: {text:?}");

    // The process ends: input is refused, with its own code.
    session.input(epoch, b"\n").await.expect("input");
    wait_exited(&session).await;
    assert_eq!(
        session.input(epoch, b"late\n").await.expect_err("input after the end").code,
        ErrorCode::TerminalExited
    );
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_the_exit_shows_in_the_status() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("echo bye; exit 3", dir.path()).await;
    wait_exited(&session).await;
    let status = session.status().borrow().clone();
    assert_eq!(status.exit, Some(ExitStatus::Code(3)));
    assert!(
        wait_for(&session, "bye").await.contains("bye"),
        "output before the exit is in the log"
    );
    // The screen of an ended terminal stays readable.
    let snapshot = session.snapshot().await.expect("a snapshot after the end");
    assert!(String::from_utf8_lossy(&snapshot.bytes).contains("bye"));
    assert_eq!(session.stop().await, ExitStatus::Code(3));
    assert_eq!(session.stop().await, ExitStatus::Code(3), "a second stop gives the same status");
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_resize_reaches_the_process_and_the_status() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("read a; stty size; read b", dir.path()).await;
    let epoch = session.status().borrow().epoch;
    session.resize(100, 30).await.expect("resize");
    assert_eq!((session.status().borrow().cols, session.status().borrow().rows), (100, 30));
    session.input(epoch, b"\n").await.expect("input");
    wait_for(&session, "30 100").await;

    for (cols, rows) in [(1, 24), (80, 1), (1001, 24), (80, 1001), (0, 0)] {
        assert_eq!(
            session.resize(cols, rows).await.expect_err("a size outside the limits").code,
            ErrorCode::InvalidArgument,
            "{cols} by {rows}"
        );
    }
    session.resize(2, 2).await.expect("the smallest size");
    session.resize(1000, 1000).await.expect("the largest size");
    assert_eq!(session.snapshot().await.expect("snapshot").cols, 1000);

    session.input(epoch, b"\n").await.expect("input");
    wait_exited(&session).await;
    assert_eq!(
        session.resize(80, 24).await.expect_err("resize after the end").code,
        ErrorCode::TerminalExited
    );
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_a_query_is_answered_by_the_host_and_blanked_in_the_log() {
    // The script asks for the cursor position and prints what it got back.
    let dir = tempfile::tempdir().expect("temp dir");
    let script = "stty raw -echo; printf 'ab\\033[6n'; dd bs=1 count=6 2>/dev/null | od -An -c | tr -d ' \\n'; printf 'END'; sleep 30";
    let session = start(script, dir.path()).await;
    let text = wait_for(&session, "END").await;
    assert!(
        text.contains("033[1;3R"),
        "the process did not get the answer of the host: {text:?}"
    );
    let log = log_from(&session, 0);
    assert_eq!(&log[..6], b"ab\0\0\0\0", "the query is replaced by NUL bytes of its length");
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_the_title_shows_in_the_status() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("printf '\\033]2;my title\\007'; read x", dir.path()).await;
    let mut status = session.status();
    tokio::time::timeout(PATIENCE, status.wait_for(|s| s.title == "my title"))
        .await
        .expect("the title in time")
        .expect("the status channel");
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_a_snapshot_and_the_log_after_it_give_the_screen() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start(
        "i=0; while [ $i -lt 100 ]; do echo \"row $i\"; i=$((i+1)); done; read x; echo after-the-snapshot; read y",
        dir.path(),
    )
    .await;
    let epoch = session.status().borrow().epoch;
    wait_for(&session, "row 99").await;
    let snapshot = session.snapshot().await.expect("snapshot");
    assert_eq!(snapshot.epoch, epoch);
    assert!(snapshot.offset <= session.log().end());

    session.input(epoch, b"\n").await.expect("input");
    wait_for(&session, "after-the-snapshot").await;

    // A viewer: the snapshot, then the log from its offset.
    let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
    viewer.process(&snapshot.bytes);
    viewer.process(&log_from(&session, snapshot.offset));
    // The straight way: the whole log.
    let mut straight = Screen::new(80, 24);
    straight.process(&log_from(&session, 0));
    assert_eq!(viewer.fingerprint(), straight.fingerprint());
    assert!(viewer.fingerprint().contains("row 0") && viewer.fingerprint().contains("after-the-snapshot"));
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_stop_ends_every_process_and_writes_the_clean_marker() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("sleep 300 & echo bg:$!; echo ready; wait", dir.path()).await;
    let text = wait_for(&session, "ready").await;
    let pid: u32 = text
        .split("bg:")
        .nth(1)
        .expect("bg")
        .chars()
        .take_while(char::is_ascii_digit)
        .collect::<String>()
        .parse()
        .expect("a pid");
    assert!(!*session.closed().borrow());

    let started = Instant::now();
    session.stop().await;
    assert!(started.elapsed() < Duration::from_secs(10), "stop took {:?}", started.elapsed());
    assert!(*session.closed().borrow(), "closed turns true after the stop");
    assert_eq!(session.status().borrow().state, State::Exited);
    let mut gone = false;
    for _ in 0..100 {
        if procinfo::start_time(pid).is_err() {
            gone = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(gone, "the background process of the terminal is still there");

    let meta = std::fs::read_to_string(dir.path().join("meta")).expect("meta");
    let end = session.log().end();
    assert_eq!(meta.lines().last(), Some(format!("clean {end}").as_str()), "meta: {meta:?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_a_new_process_on_an_old_log_is_a_new_epoch_with_the_history() {
    let dir = tempfile::tempdir().expect("temp dir");
    let first = start(
        "echo first-run-output; printf '\\033[?1049h\\033[?2004hin-the-other-screen'; read x",
        dir.path(),
    )
    .await;
    wait_for(&first, "in-the-other-screen").await;
    first.stop().await;
    let old_end = first.log().end();
    drop(first);

    let second = TerminalSession::start(sh("echo second-run-output; read x"), dir.path(), Some("host restarted"), options())
        .await
        .expect("the second session");
    assert_eq!(second.status().borrow().epoch, 2, "a new process is a new epoch");
    let text = wait_for(&second, "second-run-output").await;
    let (history, notice, shell) = (
        text.find("first-run-output").expect("history"),
        text.find("[host restarted]").expect("notice"),
        text.find("second-run-output").expect("shell"),
    );
    assert!(
        history < notice && notice < shell,
        "the history, then the notice, then the new shell"
    );
    assert!(second.log().end() > old_end, "offsets go on");

    // A viewer with no copy gets the history in its snapshot, on the normal
    // screen: the notice left the alternate screen and reset the modes.
    let snapshot = second.snapshot().await.expect("snapshot");
    assert_eq!(snapshot.epoch, 2);
    let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
    viewer.process(&snapshot.bytes);
    viewer.process(&log_from(&second, snapshot.offset));
    let seen = viewer.fingerprint();
    assert!(seen.starts_with("alt=false"), "{seen}");
    assert!(seen.contains("first-run-output") && seen.contains("[host restarted]") && seen.contains("second-run-output"));
    assert!(!seen.contains("\\u{1b}[?2004h"), "bracketed paste of the old process is off again");
    second.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_yes_stops_on_ctrl_c_in_under_150_ms_with_a_slow_viewer() {
    // ARCHITECTURE.md section 16, test 3. A viewer that reads slowly must not
    // slow the terminal: there is no queue for it to fill. The laptop can be
    // very busy, so the best of three runs counts.
    let mut best = Duration::MAX;
    for _ in 0..3 {
        let dir = tempfile::tempdir().expect("temp dir");
        let session = start("yes bastion-is-reading-at-full-speed", dir.path()).await;
        let epoch = session.status().borrow().epoch;
        // The slow viewer: it reads 100 bytes every 50 ms and falls far behind.
        let slow = session.clone();
        let viewer = tokio::spawn(async move {
            let (reader, mut at, mut buf) = (slow.log(), 0u64, [0u8; 100]);
            loop {
                at += reader.read(at, &mut buf).unwrap_or(0) as u64;
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        });
        let mut end = session.end();
        tokio::time::timeout(PATIENCE, end.wait_for(|e| *e > 2_000_000))
            .await
            .expect("yes prints fast")
            .expect("the end channel");

        let pressed = Instant::now();
        session.input(epoch, b"\x03").await.expect("Ctrl-C");
        wait_exited(&session).await;
        best = best.min(pressed.elapsed());
        viewer.abort();
        assert_eq!(session.status().borrow().exit, Some(ExitStatus::Signal("SIGINT".into())));
        session.stop().await;
        if best < Duration::from_millis(150) {
            break;
        }
    }
    assert!(best < Duration::from_millis(150), "yes took {best:?} to stop after Ctrl-C");
}

/// The lines of a screen that hold text, from the top.
fn lines_of(session_text: &str) -> Vec<String> {
    session_text
        .lines()
        .map(|l| l.trim_end().to_string())
        .filter(|l| !l.is_empty())
        .collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_the_restart_notice_comes_after_the_history_and_never_over_it() {
    // Three cases of what the old process left: a plain screen, a scroll
    // region, and a scroll region with the origin mode.
    for old_process in [
        "printf 'line-one\\nline-two\\nline-three\\n'; read x",
        "printf '\\033[1;8rline-one\\nline-two\\nline-three\\n'; read x",
        "printf '\\033[1;8r\\033[?6hline-one\\nline-two\\nline-three\\n'; read x",
        // The cursor is back on the first line, above the two others.
        "printf 'line-one\\nline-two\\nline-three\\033[1;4H'; read x",
    ] {
        let dir = tempfile::tempdir().expect("temp dir");
        let first = start(old_process, dir.path()).await;
        wait_for(&first, "line-three").await;
        first.stop().await;
        drop(first);

        let second = TerminalSession::start(sh("echo new-shell; read x"), dir.path(), Some("host restarted"), options())
            .await
            .expect("the second session");
        wait_for(&second, "new-shell").await;
        let snapshot = second.snapshot().await.expect("snapshot");
        let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
        viewer.process(&snapshot.bytes);
        viewer.process(&log_from(&second, snapshot.offset));
        assert_eq!(
            lines_of(&viewer.text()),
            ["line-one", "line-two", "line-three", "[host restarted]", "new-shell"],
            "after: {old_process}"
        );
        second.stop().await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_a_resize_does_not_wait_for_input_that_the_program_does_not_read() {
    // The program reads nothing for two seconds, and a paste waits for it.
    // The size of the terminal must change at once all the same.
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("stty raw -echo; echo ready; sleep 2; stty size; echo done; sleep 30", dir.path()).await;
    wait_for(&session, "ready").await;
    let epoch = session.status().borrow().epoch;
    session.input(epoch, &vec![b'x'; 200_000]).await.expect("input");
    session.resize(100, 30).await.expect("resize");
    let text = wait_for(&session, "done").await;
    assert!(text.contains("30 100"), "the program saw the old size: {text:?}");
    session.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e06_input_for_a_program_that_never_reads_has_a_limit() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("stty raw -echo; echo ready; sleep 60", dir.path()).await;
    wait_for(&session, "ready").await;
    let epoch = session.status().borrow().epoch;
    let megabyte = vec![b'x'; 1024 * 1024];
    let mut taken = 0;
    let refused = loop {
        match session.input(epoch, &megabyte).await {
            Ok(()) => taken += 1,
            Err(error) => break error,
        }
        assert!(taken <= 8, "{taken} MiB of input wait for a program that reads nothing");
    };
    assert_eq!(refused.code, ErrorCode::LimitExceeded);
    assert!(taken >= 3, "only {taken} MiB were taken before the limit of 4 MiB");
    // The terminal itself still works.
    session.resize(90, 20).await.expect("resize");
    session.stop().await;
}
