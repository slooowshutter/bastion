//! Tests of card E1702: the "Setup" terminal of a new workspace shows each
//! step (CONTRACTS-17.md 3.3). A real engine, registry, store and git; the
//! shell of every terminal is `/bin/sh`.

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use bastion_core::limits::PORT_BLOCK;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{WorkspaceState, WorkspaceStep};
use bastion_term::screen::Screen;
use bastion_term::session::{State, TerminalSession};
use common::engine_world::{EngineWorld, PATIENCE};
use common::{git, write};

/// The one terminal named "Setup" of a workspace.
fn setup_terminal(w: &EngineWorld, workspace_id: &str) -> (String, TerminalSession) {
    let named: Vec<String> = w
        .registry
        .host_snapshot()
        .terminals
        .into_iter()
        .filter(|terminal| terminal.workspace_id == workspace_id && terminal.name == "Setup")
        .map(|terminal| terminal.terminal_id)
        .collect();
    assert_eq!(named.len(), 1, "one Setup terminal: {named:?}");
    let session = w.registry.session(&named[0]).expect("its session");
    (named[0].clone(), session)
}

/// The rows of the screen as a viewer sees it, trimmed, each time as "Ts",
/// with no empty row at the end.
async fn rows(session: &TerminalSession) -> Vec<String> {
    let snapshot = session.snapshot().await.expect("snapshot");
    let mut viewer = Screen::new(snapshot.cols, snapshot.rows);
    viewer.process(&snapshot.bytes);
    let mut rows: Vec<String> = viewer.text().lines().map(|row| timeless(row.trim_end())).collect();
    while rows.last().is_some_and(|row| row.is_empty()) {
        rows.pop();
    }
    rows
}

async fn rows_when(session: &TerminalSession, what: &str, done: impl Fn(&[String]) -> bool) -> Vec<String> {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let rows = rows(session).await;
        if done(&rows) {
            return rows;
        }
        assert!(Instant::now() < deadline, "{what}: {rows:#?}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// "12.3s" becomes "Ts": a time is never the same twice.
fn timeless(row: &str) -> String {
    let chars: Vec<char> = row.chars().collect();
    let mut out = String::new();
    let mut at = 0;
    while at < chars.len() {
        let mut digits = at;
        while digits < chars.len() && chars[digits].is_ascii_digit() {
            digits += 1;
        }
        let timed = digits > at
            && chars.get(digits) == Some(&'.')
            && chars.get(digits + 1).is_some_and(char::is_ascii_digit)
            && chars.get(digits + 2) == Some(&'s');
        if timed {
            out.push_str("Ts");
            at = digits + 3;
        } else {
            out.push(chars[at]);
            at += 1;
        }
    }
    out
}

/// Every byte of the log of a terminal, as text.
fn log_text(session: &TerminalSession) -> String {
    let reader = session.log();
    let (end, mut at, mut out) = (reader.end(), 0u64, Vec::new());
    let mut buf = vec![0u8; 64 * 1024];
    while at < end {
        let n = reader.read(at, &mut buf).expect("the log reads");
        out.extend_from_slice(&buf[..n]);
        at += n as u64;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// The first rows of a new workspace, its header aside.
fn worktree_rows(w: &EngineWorld, workspace: &pb::Workspace) -> Vec<String> {
    let head = git(&w.folder(&workspace.workspace_id), &["rev-parse", "HEAD"]);
    vec![
        String::new(),
        "▶ Worktree".to_string(),
        "  ✔ git fetch origin main (Ts)".to_string(),
        format!("  ✔ branch {} from origin/main at {} (Ts)", workspace.branch, &head[..7]),
        "▶ Files".to_string(),
        "  ✔ copied .env (1 file)".to_string(),
    ]
}

fn ports_row(base: u32) -> String {
    format!("  ✔ ports {base} to {} (BASTION_PORT={base})", base + PORT_BLOCK - 1)
}

fn assert_header(row: &str, what: &str, workspace: &pb::Workspace, from: &str) {
    let start = format!("bastion ❯ {what} {} · ", workspace.name);
    let end = format!(" · from {from}");
    assert!(
        row.starts_with(&start) && row.ends_with(&end) && row.len() > start.len() + end.len(),
        "the header names the workspace, the machine and the start: {row:?}"
    );
}

async fn approve(w: &EngineWorld, project: &pb::Project) {
    let update = Body::UpdateProject(pb::UpdateProject {
        project_id: project.project_id.clone(),
        name: project.name.clone(),
        organization_id: project.organization_id.clone(),
        settings: project.settings.clone(),
        branch_prefix: project.branch_prefix.clone(),
        approve_setup: true,
    });
    assert!(w.run(update).await.is_ok());
}

async fn wait_for_file(path: &Path) -> String {
    let deadline = Instant::now() + PATIENCE;
    loop {
        if let Ok(text) = std::fs::read_to_string(path)
            && !text.is_empty()
        {
            return text;
        }
        assert!(Instant::now() < deadline, "no {}", path.display());
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// A workspace that is made and waited for until it is not `CREATING`.
async fn settled(w: &EngineWorld, body: Body) -> pb::Workspace {
    let Ok(Outcome::Workspace(created)) = w.run(body).await else {
        panic!("no workspace")
    };
    let deadline = Instant::now() + PATIENCE;
    loop {
        let workspace = w.stored_workspace(&created.workspace_id);
        if workspace.state != WorkspaceState::Creating as i32 {
            return workspace;
        }
        assert!(Instant::now() < deadline, "the workspace never settled: {workspace:?}");
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_workspace_with_no_setup_command_gets_its_setup_terminal_with_each_step() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", r#"{"sharedFolders": ["data"]}"#).await;
    let workspace = w.workspace(&project.project_id).await;
    assert!(workspace.setup_terminal_id.is_empty(), "no setup command: no ID in the row");
    let (_, session) = setup_terminal(&w, &workspace.workspace_id);

    // The lines of the engine, then the first prompt of the shell under them.
    let rows = rows_when(&session, "the steps and the prompt", |rows| {
        rows.iter().any(|row| row.starts_with("✔ Ready in")) && !rows.last().is_some_and(|row| row.starts_with("✔ Ready in"))
    })
    .await;
    assert_header(&rows[0], "new workspace", &workspace, "main");
    let mut expected = worktree_rows(&w, &workspace);
    expected.extend([
        "  ✔ linked data to the main folder".to_string(),
        "  ✔ made .context".to_string(),
        ports_row(workspace.port_base),
        "✔ Ready in Ts".to_string(),
    ]);
    assert_eq!(rows[1..=expected.len()], expected[..], "{rows:#?}");
    assert_eq!(rows.len(), expected.len() + 2, "the prompt of the shell is the last row: {rows:#?}");
    assert!(!rows[rows.len() - 1].is_empty());

    // In the theme's colors.
    let log = log_text(&session);
    for colored in [
        "\x1b[2mbastion ❯\x1b[0m new workspace",
        "\x1b[1m▶ Worktree\x1b[0m",
        "  \x1b[32m✔\x1b[0m git fetch origin main \x1b[2m(",
        "\x1b[32m✔\x1b[0m Ready in ",
    ] {
        assert!(log.contains(colored), "{colored:?} in {log:?}");
    }
    // The shell never read a line of the engine as a command.
    assert!(rows.iter().all(|row| !row.contains("not found")), "{rows:#?}");
    assert_eq!(session.status().borrow().state, State::Running, "the terminal stays");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_setup_command_runs_under_the_steps_with_the_port_of_the_workspace() {
    let w = EngineWorld::new("exit 1").await;
    let project = w
        .project("alpha", r#"{"setupCommand": "echo \"port=$BASTION_PORT\" > setup.out"}"#)
        .await;
    approve(&w, &project).await;
    let workspace = w.workspace(&project.project_id).await;
    let (terminal_id, session) = setup_terminal(&w, &workspace.workspace_id);
    assert_eq!(
        workspace.setup_terminal_id, terminal_id,
        "the terminal of the steps runs the command"
    );
    // The terminal opened before the step PORTS, and its shell has the block.
    assert_eq!(
        wait_for_file(&w.folder(&workspace.workspace_id).join("setup.out")).await,
        format!("port={}\n", workspace.port_base)
    );

    let rows = rows_when(&session, "the command under the steps", |rows| {
        rows.iter().any(|row| row.contains("setup.out"))
    })
    .await;
    assert_header(&rows[0], "new workspace", &workspace, "main");
    let mut expected = worktree_rows(&w, &workspace);
    expected.extend([
        "  ✔ made .context".to_string(),
        ports_row(workspace.port_base),
        "▶ Setup".to_string(),
    ]);
    assert_eq!(rows[1..=expected.len()], expected[..], "{rows:#?}");
    assert!(
        rows[expected.len() + 1].ends_with("echo \"port=$BASTION_PORT\" > setup.out"),
        "the shell's prompt with the command, right under the steps: {rows:#?}"
    );
    assert!(rows.iter().all(|row| !row.contains("Ready in")), "{rows:#?}");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_setup_command_that_is_not_approved_is_said_and_waits() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", r#"{"setupCommand": "echo ran > setup.out"}"#).await;
    let workspace = w.workspace(&project.project_id).await;
    let (_, session) = setup_terminal(&w, &workspace.workspace_id);
    let rows = rows_when(&session, "the command at the prompt", |rows| {
        rows.last().is_some_and(|row| row.ends_with("echo ran > setup.out"))
    })
    .await;
    let setup = rows.iter().position(|row| row == "▶ Setup").expect("the group Setup");
    assert_eq!(
        rows[setup + 1],
        "    This setup command is new on this machine. Read it, then press Return to run it."
    );
    assert_eq!(setup + 3, rows.len(), "then the prompt with the command: {rows:#?}");
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!w.folder(&workspace.workspace_id).join("setup.out").exists(), "it was not entered");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_step_that_fails_writes_its_cause_and_a_retry_goes_on_in_the_same_terminal() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    // The engine's settings give no port block: the step PORTS fails.
    let settings = w.top.join("root/state/settings.json");
    write(&settings, r#"{ "port_block_start": "45000" }"#);
    let failed = settled(
        &w,
        Body::CreateWorkspace(pb::CreateWorkspace {
            project_id: project.project_id.clone(),
            ..Default::default()
        }),
    )
    .await;
    assert_eq!(
        (failed.state, failed.step, failed.port_base),
        (WorkspaceState::Failed as i32, WorkspaceStep::Ports as i32, 0),
        "{failed:?}"
    );
    let (terminal_id, session) = setup_terminal(&w, &failed.workspace_id);
    let rows = rows_when(&session, "the cross and the prompt", |rows| {
        rows.iter().any(|row| row.starts_with("  ✕")) && !rows.last().is_some_and(|row| row.starts_with("  ✕"))
    })
    .await;
    assert_header(&rows[0], "new workspace", &failed, "main");
    let mut expected = worktree_rows(&w, &failed);
    expected.push("  ✔ made .context".to_string());
    assert_eq!(rows[1..=expected.len()], expected[..], "{rows:#?}");
    let cross = &rows[expected.len() + 1];
    let message = failed.error.expect("an error").message;
    assert_eq!(*cross, format!("  ✕ Taking ports: {}", message.lines().next().expect("a line")));
    assert!(rows.iter().all(|row| !row.starts_with("✔ Ready")), "{rows:#?}");
    assert_eq!(session.status().borrow().state, State::Running, "the terminal stays open");

    // Fixed, and tried again: the same terminal goes on.
    std::fs::remove_file(&settings).expect("remove");
    let retried = settled(
        &w,
        Body::RetryWorkspace(pb::RetryWorkspace {
            workspace_id: failed.workspace_id.clone(),
        }),
    )
    .await;
    assert_eq!(retried.state, WorkspaceState::Ready as i32, "{retried:?}");
    let (same, session) = setup_terminal(&w, &failed.workspace_id);
    assert_eq!(same, terminal_id);
    let rows = rows_when(&session, "the retry and the prompt", |rows| {
        rows.iter().any(|row| row.starts_with("✔ Ready in")) && !rows.last().is_some_and(|row| row.starts_with("✔ Ready in"))
    })
    .await;
    let at = rows.iter().position(|row| row == cross).expect("the cross stays");
    assert_eq!(rows[at + 1], "", "a blank line between two tries: {rows:#?}");
    assert_header(&rows[at + 2], "retry workspace", &retried, "origin/main");
    assert_eq!(
        rows[at + 3..rows.len() - 1],
        [
            String::new(),
            "▶ Files".to_string(),
            ports_row(retried.port_base),
            "✔ Ready in Ts".to_string()
        ],
        "{rows:#?}"
    );
    w.registry.shutdown().await;
}

/// Review finding: the Setup shell of a try that had no port block (the
/// engine's settings gave none) never runs the setup command of a retry
/// that took one: the command runs in a new Setup terminal, with the port,
/// under the lines of the retry.
#[tokio::test(flavor = "multi_thread")]
async fn e1702_a_retry_runs_the_setup_command_with_the_port_that_it_took() {
    let w = EngineWorld::new("exit 1").await;
    let project = w
        .project("alpha", r#"{"setupCommand": "echo \"port=$BASTION_PORT\" > setup.out"}"#)
        .await;
    approve(&w, &project).await;
    let settings = w.top.join("root/state/settings.json");
    write(&settings, r#"{ "port_block_start": "45000" }"#);
    let failed = settled(
        &w,
        Body::CreateWorkspace(pb::CreateWorkspace {
            project_id: project.project_id.clone(),
            ..Default::default()
        }),
    )
    .await;
    assert_eq!(
        (failed.state, failed.step, failed.port_base),
        (WorkspaceState::Failed as i32, WorkspaceStep::Ports as i32, 0),
        "{failed:?}"
    );
    let (stale, _) = setup_terminal(&w, &failed.workspace_id);

    std::fs::remove_file(&settings).expect("remove");
    let retried = settled(
        &w,
        Body::RetryWorkspace(pb::RetryWorkspace {
            workspace_id: failed.workspace_id.clone(),
        }),
    )
    .await;
    assert_eq!(retried.state, WorkspaceState::Ready as i32, "{retried:?}");
    assert_ne!(retried.port_base, 0);
    assert_eq!(
        wait_for_file(&w.folder(&retried.workspace_id).join("setup.out")).await,
        format!("port={}\n", retried.port_base),
        "the command has the port of the workspace"
    );
    let (terminal_id, session) = setup_terminal(&w, &retried.workspace_id);
    assert_ne!(terminal_id, stale, "the shell with no port is gone");
    assert_eq!(retried.setup_terminal_id, terminal_id);
    let rows = rows_when(&session, "the lines of the retry and the command", |rows| {
        rows.iter().any(|row| row.contains("setup.out"))
    })
    .await;
    assert!(rows.contains(&ports_row(retried.port_base)), "{rows:#?}");
    assert!(rows.iter().any(|row| row == "▶ Setup"), "{rows:#?}");
    w.registry.shutdown().await;
}
