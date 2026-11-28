//! Tests of card E1702: a note of the engine in a terminal
//! (CONTRACTS-17.md 3.3, rules 1 and 4). Every test starts real processes.

mod common;

use common::{log_from, log_text, start, wait_for};
use bastion_term::screen::Screen;
use bastion_term::session::TerminalSession;

/// The screen as a viewer of a snapshot sees it, one trimmed line for each
/// row, with no empty row at the end.
async fn screen(session: &TerminalSession) -> Vec<String> {
    let snapshot = session.snapshot().await.expect("snapshot");
    let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
    viewer.process(&snapshot.bytes);
    rows(&viewer)
}

/// The screen of a viewer that reads the whole log.
fn screen_of_log(session: &TerminalSession) -> Vec<String> {
    let mut viewer = Screen::new(80, 24);
    viewer.process(&log_from(session, 0));
    rows(&viewer)
}

fn rows(screen: &Screen) -> Vec<String> {
    let mut rows: Vec<String> = screen.text().lines().map(|row| row.trim_end().to_string()).collect();
    while rows.last().is_some_and(|row| row.is_empty()) {
        rows.pop();
    }
    rows
}

fn epoch(session: &TerminalSession) -> u32 {
    session.status().borrow().epoch
}

#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_note_shows_on_the_screen_and_in_the_log_and_never_reaches_the_process() {
    let dir = tempfile::tempdir().expect("temp dir");
    // A shell that echoes its input: a note that reached it would show as "got:".
    let session = start("while IFS= read -r line; do echo \"got:$line\"; done", dir.path()).await;
    session.note(b"\x1b[2mfrom the engine\x1b[0m\r\n").await.expect("the note");
    session.input(epoch(&session), b"ping\n").await.expect("input");
    let log = wait_for(&session, "got:ping").await;
    assert!(
        log.contains("\x1b[2mfrom the engine\x1b[0m\r\n"),
        "the note is in the log as it was given: {log:?}"
    );
    assert_eq!(log.matches("got:").count(), 1, "the process read only the input: {log:?}");
    assert!(!log.contains("got:from") && !log.contains("got:\x1b"), "{log:?}");
    let shown = screen(&session).await;
    assert_eq!(shown.first().map(String::as_str), Some("from the engine"), "{shown:?}");
    assert!(shown.contains(&"got:ping".to_string()), "{shown:?}");
    session.stop().await;
}

/// Rule 4: a prompt that came first is written again under the notes, a
/// prompt on two lines too, and the shell goes on where its prompt is.
#[tokio::test(flavor = "multi_thread")]
async fn e1702_notes_go_above_the_first_prompt_and_the_shell_goes_on_under_them() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("printf 'first line\\nprompt> '; read x; echo \"read:$x\"; read y", dir.path()).await;
    wait_for(&session, "prompt> ").await;
    session.note(b"one\r\n").await.expect("a note");
    session.note(b"\x1b[32mtwo\x1b[0m\r\n").await.expect("a second note");
    assert_eq!(screen(&session).await, ["one", "two", "first line", "prompt>"]);
    assert_eq!(
        screen_of_log(&session),
        ["one", "two", "first line", "prompt>"],
        "a viewer of the log sees the same"
    );

    session.input(epoch(&session), b"abc\n").await.expect("input");
    wait_for(&session, "read:abc").await;
    let expected = ["one", "two", "first line", "prompt> abc", "read:abc"];
    assert_eq!(screen(&session).await, expected, "the echo is on the line of the prompt");
    assert_eq!(screen_of_log(&session), expected);
    session.stop().await;
}

/// After input, what the process wrote before is history: a note goes
/// under it, above the line where the cursor is.
#[tokio::test(flavor = "multi_thread")]
async fn e1702_after_input_a_note_goes_above_the_line_of_the_cursor() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("printf 'p1> '; read x; printf 'out one\\nout two\\np2> '; read y", dir.path()).await;
    wait_for(&session, "p1> ").await;
    session.input(epoch(&session), b"a\n").await.expect("input");
    wait_for(&session, "p2> ").await;
    session.note(b"later\r\n").await.expect("the note");
    let expected = ["p1> a", "out one", "out two", "later", "p2>"];
    assert_eq!(screen(&session).await, expected);
    assert_eq!(screen_of_log(&session), expected);
    session.stop().await;
}

/// Output too long to write again: the note starts on a line of its own.
#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_note_after_a_long_line_starts_on_a_new_line() {
    let dir = tempfile::tempdir().expect("temp dir");
    let session = start("printf '%5000s' '' | tr ' ' x; read y", dir.path()).await;
    wait_for(&session, &"x".repeat(5000)).await;
    session.note(b"note\r\n").await.expect("the note");
    let shown = screen(&session).await;
    assert_eq!(shown.last().map(String::as_str), Some("note"), "{shown:?}");
    // The text of a screen joins the rows of a line that wrapped.
    let above = &shown[shown.len() - 2];
    assert!(
        above.len() % 80 == 5000 % 80 && above.chars().all(|c| c == 'x'),
        "the long line stays whole above it: {above:?}"
    );
    assert_eq!(
        log_text(&session).matches('x').count(),
        5000,
        "nothing of the output is written twice"
    );
    session.stop().await;
}
