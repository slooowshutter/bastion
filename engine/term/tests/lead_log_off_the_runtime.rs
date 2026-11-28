//! Review finding 17: the disk work of a terminal log runs off the async
//! workers. Each test puts a FIFO where the log has a file, so that the
//! open of that file waits until the test opens the other side. Meanwhile
//! the runtime of the test, which has one thread, must still run a timer.

mod common;

use std::fs::{File, OpenOptions};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::time::Duration;

use common::{PATIENCE, options, sh, small_log};
use bastion_core::EngineError;
use bastion_protocol::pb;
use bastion_term::resume;
use bastion_term::session::TerminalSession;
use tokio::sync::oneshot;

fn fifo(path: &Path) {
    let made = std::process::Command::new("mkfifo").arg(path).status().expect("mkfifo runs");
    assert!(made.success(), "no FIFO at {path:?}");
}

/// The side of the FIFO that the test opens.
enum Side {
    /// The session writes: the test reads everything, and gives it back.
    Reader,
    /// The session reads: the test opens and closes a writer.
    Writer,
}

/// The other side of a FIFO, opened on a thread of its own when the test
/// says so. A runtime that the disk work blocks would never say so: after
/// `PATIENCE` the side is opened anyway and `late` is true, so the test
/// fails and does not hang.
struct Release {
    go: mpsc::Sender<()>,
    late: Arc<AtomicBool>,
    done: oneshot::Receiver<Vec<u8>>,
}

fn release(path: PathBuf, side: Side) -> Release {
    let (go, wait) = mpsc::channel();
    let (sent, done) = oneshot::channel();
    let late = Arc::new(AtomicBool::new(false));
    let flag = late.clone();
    std::thread::spawn(move || {
        if matches!(wait.recv_timeout(PATIENCE), Err(RecvTimeoutError::Timeout)) {
            flag.store(true, Ordering::SeqCst);
        }
        let mut got = Vec::new();
        match side {
            Side::Reader => {
                let mut fifo = File::open(&path).expect("the read side");
                fifo.read_to_end(&mut got).expect("the bytes of the session");
            }
            Side::Writer => drop(OpenOptions::new().write(true).open(&path).expect("the write side")),
        }
        let _ = sent.send(got);
    });
    Release { go, late, done }
}

/// The timer runs only when no task holds the one thread of the runtime.
/// The FIFO is let go only after it ran.
async fn runtime_still_runs(release: &Release) {
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(
        !release.late.load(Ordering::SeqCst),
        "the runtime stood still while the terminal log waited for the disk"
    );
    let _ = release.go.send(());
}

// Review finding 17: an append of output waits for the disk on a blocking thread.
#[tokio::test]
async fn lead_an_append_that_waits_for_the_disk_leaves_the_runtime_free() {
    let dir = tempfile::tempdir().expect("temp dir");
    let segment = dir.path().join("00000000000000000000.seg");
    fifo(&segment);
    let printed = dir.path().join("printed");
    let script = format!("printf hello; : > '{}'; exec sleep 30", printed.display());
    let session = TerminalSession::start(sh(&script), dir.path(), None, options())
        .await
        .expect("the session starts");
    let release = release(segment, Side::Reader);

    // The output is in the terminal: the session reads it, and its first
    // append opens the segment, which waits for a reader.
    while !tokio::fs::try_exists(&printed).await.expect("a look for the marker") {
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    runtime_still_runs(&release).await;

    // The end moves only after the bytes are in the log.
    let mut end = session.end();
    tokio::time::timeout(PATIENCE, end.wait_for(|end| *end >= 5))
        .await
        .expect("the end moves")
        .expect("the end channel");
    session.stop().await;
    let logged = tokio::time::timeout(PATIENCE, release.done).await.expect("the log closes");
    assert_eq!(logged.expect("the bytes"), b"hello");
}

// Review finding 17: the open and the replay of an old log run on a blocking thread.
#[tokio::test]
async fn lead_a_start_that_replays_a_log_waiting_for_the_disk_leaves_the_runtime_free() {
    let dir = tempfile::tempdir().expect("temp dir");
    // An old log that stopped cleanly at 1,050, in segments of 1,000. The
    // replay reads its first segment, a FIFO, first.
    std::fs::write(dir.path().join("meta"), "epoch 1 0 new\nopen\nclean 1050\n").expect("meta");
    std::fs::write(dir.path().join("00000000000000001000.seg"), [b'x'; 50]).expect("the last segment");
    let segment = dir.path().join("00000000000000000000.seg");
    fifo(&segment);
    let release = release(segment, Side::Writer);

    let log_dir = dir.path().to_path_buf();
    let starting = tokio::spawn(async move { TerminalSession::start(sh("exec sleep 30"), &log_dir, None, small_log()).await });
    runtime_still_runs(&release).await;

    // A FIFO is no file of a log: the replay stops there, as at any read error.
    let session = tokio::time::timeout(PATIENCE, starting)
        .await
        .expect("the start ends")
        .expect("the start task")
        .expect("the session starts");
    assert_eq!(session.status().borrow().epoch, 2);
    session.stop().await;
}

// Review finding 17: a viewer reads the log on a blocking thread.
#[tokio::test]
async fn lead_a_viewer_read_that_waits_for_the_disk_leaves_the_runtime_free() {
    let dir = tempfile::tempdir().expect("temp dir");
    let script = "i=0; while [ $i -lt 30 ]; do echo 0123456789012345678901234567890123456789; i=$((i+1)); done; exec sleep 30";
    let session = TerminalSession::start(sh(script), dir.path(), None, small_log())
        .await
        .expect("the session starts");
    let mut end = session.end();
    tokio::time::timeout(PATIENCE, end.wait_for(|end| *end > 1_000))
        .await
        .expect("the output is logged")
        .expect("the end channel");

    // The first segment is closed now. A FIFO takes its place, so a viewer
    // from offset 0 waits on its open.
    let segment = dir.path().join("00000000000000000000.seg");
    std::fs::remove_file(&segment).expect("the first segment goes");
    fifo(&segment);
    let release = release(segment, Side::Writer);
    let position = pb::Position {
        epoch: session.status().borrow().epoch,
        at: 0,
    };
    let serving = tokio::spawn(resume::serve(session.clone(), 1, Some(position), |_frame| {
        std::future::ready(Ok::<(), EngineError>(()))
    }));
    runtime_still_runs(&release).await;

    // A FIFO is no file of a log: the stream ends with the cause.
    let served = tokio::time::timeout(PATIENCE, serving)
        .await
        .expect("the stream ends")
        .expect("the serve task");
    assert!(served.is_err(), "a read of a FIFO cannot succeed: {served:?}");
    session.stop().await;
}
