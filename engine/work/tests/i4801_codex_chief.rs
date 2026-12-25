//! The owner approves a draft over a real app socket. The offline fixture
//! ends normally without reporting, so its result must stay unconfirmed.
//!
//! To exercise the installed Codex worker, build bastion-cli and compile
//! this test with cargo test --no-run. Stage the test beside the matching
//! bastion executable, just as the engine expects for its MCP server. Run
//! the test executable from a clean environment with BASTION_LIVE_CODEX
//! set to the absolute path of the signed-in Codex CLI. This uses one
//! synthetic worker turn on that account. Chief always uses a local fixture.
mod common;
mod support;

use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;

use bastion_core::{
    BUILD,
    limits::{AGENT_INIT_WAIT, DEBUG_FILE_POLL, HUB_READY_WAIT},
};
use bastion_net::client::{Client, Credentials};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_net::local::LocalListener;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, WorkerOutcome, agent_event::Body as Event, command::Body, command_result::Result as Outcome};
use serde_json::json;
use support::{P4World, PATIENCE};
use tokio::sync::watch;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

async fn command(app: &mut Client, body: Body) -> TestResult<Outcome> {
    match app.command(body).await?.result {
        Some(Outcome::Error(error)) => Err(format!("app command rejected ({:?})", error.code()).into()),
        Some(result) => Ok(result),
        None => Err("no app command result".into()),
    }
}

// ASK can require a separate confirmation for an MCP tool. Never authorize
// any different action, including another report in this same chat.
async fn allow_report(world: &P4World, app: &mut Client, chat: &str, assignment: &str) -> TestResult {
    let (_, reset) = world.session(chat).await.reset.ok_or("missing worker session")?;
    let [approval] = reset.pending_approvals.as_slice() else {
        return Err("expected one pending approval".into());
    };
    let Some(Event::ApprovalRequested(request)) = &approval.body else {
        return Err("missing approval request".into());
    };
    if request.tool_name != "mcp__bastion__report_to_chief" || request.input_cut || approval.item_id.is_empty() {
        return Err("unexpected worker tool or unverified request".into());
    }
    let input: serde_json::Value = serde_json::from_str(&request.input_json)?;
    if input != json!({"assignment":assignment, "outcome":"completed", "summary":"4", "checks":"mental arithmetic"}) {
        return Err("unexpected report arguments".into());
    }
    if !world.events(chat).await.iter().any(|event| {
        event.turn_id == approval.turn_id && matches!(&event.body, Some(Event::TurnStarted(start)) if start.prompt_id == assignment)
    }) {
        return Err("report approval is for a different turn".into());
    }
    let answer = Body::AnswerApproval(pb::AnswerApproval {
        chat_id: chat.into(),
        request_id: request.request_id.clone(),
        decision: pb::ApprovalOption::AllowOnce as i32,
        ..Default::default()
    });
    if !matches!(command(app, answer).await?, Outcome::Done(_)) {
        return Err("report approval failed".into());
    }
    println!("Allowed the expected arithmetic report once.");
    Ok(())
}

async fn exercise(world: &P4World, credentials: &Credentials, live: bool) -> TestResult {
    let mut app = Client::connect_local(&world.paths().socket(), credentials).await?;
    let Outcome::Chief(home) = command(&mut app, Body::OpenChief(pb::OpenChief {})).await? else {
        return Err("missing Chief home".into());
    };
    println!("Authenticated the app and opened Chief.");
    let thread = world.chat(&home.workspace_id).await;
    let prompt = world.send(&thread.chat_id, "Check two plus two.").await;
    world.wait_state(&thread.chat_id, pb::SessionState::Idle).await;
    println!("Fixture delivered the owner message.");
    let workspace = world.workspace("sample").await;
    let agent = if live { "codex" } else { "claude" };
    world.ask_mode(agent).await;
    if live {
        let check = Body::CheckAgent(pb::CheckAgent {
            agent_id: agent.into(),
            ..Default::default()
        });
        let Outcome::AgentStatus(status) = command(&mut app, check).await? else {
            return Err("missing agent status".into());
        };
        if !status.found || status.login() != pb::AgentLogin::LoggedIn {
            return Err("a signed-in Codex CLI is required".into());
        }
        println!("Codex is installed and signed in.");
    }
    let create = Body::CreateChat(pb::CreateChat {
        workspace_id: workspace.workspace_id.clone(),
        agent: agent.into(),
        ..Default::default()
    });
    let Outcome::Chat(chat) = command(&mut app, create).await? else {
        return Err("missing worker chat".into());
    };
    // Naming a folder chat up front avoids a second inference for its title.
    let title = Body::UpdateChat(pb::UpdateChat {
        chat_id: chat.chat_id.clone(),
        title: Some("Arithmetic".into()),
        ..Default::default()
    });
    if !matches!(command(&mut app, title).await?, Outcome::Chat(chat) if chat.title == "Arithmetic") {
        return Err("could not name the worker chat".into());
    }
    let args = json!({"chat":chat.chat_id, "text":{
        "brief":"Compute 2 + 2 mentally. Only use report_to_chief, exactly once, with exactly four fields: assignment as provided, outcome 'completed', summary containing only the single digit answer, checks 'mental arithmetic'. No file access, commands, edits or other tools.",
        "requests":[{"title":"Arithmetic", "prompts":[prompt]}]
    }});
    let call = support::tools_call(json!(1), "send", args);
    let reply = world
        .hub(&support::mcp(), &thread.chat_id, &call)
        .await
        .ok_or("missing Chief response")?;
    if support::result_text(&reply).1 {
        return Err("Chief declined the assignment".into());
    }
    let actions = world.registry.host_snapshot().chief_actions;
    let [draft] = actions.as_slice() else {
        return Err("expected one draft".into());
    };
    if draft.state() != pb::ChiefActionState::Draft || draft.chat_id != chat.chat_id || !draft.text.contains("report_to_chief") {
        return Err("missing report-aware draft for the selected chat".into());
    }
    let approval = Body::DecideChiefAction(pb::DecideChiefAction {
        action_id: draft.action_id.clone(),
        decision: pb::ChiefDecisionKind::Send as i32,
        text: None,
    });
    if !matches!(command(&mut app, approval).await?, Outcome::ChiefAction(action) if action.state() == pb::ChiefActionState::Done) {
        return Err("assignment delivery failed".into());
    }
    println!("App sent one worker assignment.");
    let read = Body::ReadChiefWork(pb::ReadChiefWork {
        thread_id: thread.chat_id.clone(),
        chat_id: thread.chat_id,
        prompt_id: prompt,
        ..Default::default()
    });
    let mut previous = None;
    let mut approved = false;
    loop {
        let status = world
            .registry
            .host_snapshot()
            .chats
            .into_iter()
            .find(|c| c.chat_id == chat.chat_id)
            .ok_or("worker disappeared")?;
        let state = status.state();
        if previous != Some(state) {
            println!(
                "Worker state {state:?}, queued {}, pending approvals {}.",
                status.queued, status.pending_approvals
            );
            previous = Some(state);
            if state == pb::SessionState::RequiresAction {
                if !live || approved {
                    return Err("unexpected additional approval".into());
                }
                allow_report(world, &mut app, &chat.chat_id, &draft.action_id).await?;
                approved = true;
            }
            if matches!(state, pb::SessionState::Exited | pb::SessionState::LimitWait) {
                for event in world.events(&chat.chat_id).await {
                    match event.body {
                        Some(Event::Notice(n)) if n.level() == pb::NoticeLevel::Error => {
                            let category = match n.text.as_str() {
                                text if text.contains("could not read the MCP servers") => "MCP configuration",
                                text if text.contains("did not start in this chat") => "MCP startup",
                                text if text.contains("is named bastion") => "MCP name conflict",
                                _ => "worker setup",
                            };
                            return Err(format!("Codex failed during {category}").into());
                        }
                        Some(Event::TurnCompleted(end)) if end.status() == pb::TurnStatus::Failed => {
                            return Err("worker turn failed".into());
                        }
                        _ => {}
                    }
                }
            }
        }
        let Outcome::ChiefWork(page) = command(&mut app, read.clone()).await? else {
            return Err("missing request history".into());
        };
        let [work] = page.work.as_slice() else {
            return Err("expected one linked assignment".into());
        };
        let attempt = work.attempt.as_ref().ok_or("no worker attempt")?;
        if attempt.ended_ms != 0 {
            assert_eq!(work.chat_id, chat.chat_id);
            assert_eq!(attempt.agent, agent);
            assert_eq!(attempt.prompt_id, draft.action_id);
            assert!(!attempt.turn_id.is_empty() && !attempt.report_only && work.previous.is_empty());
            if live {
                assert_eq!(attempt.outcome(), WorkerOutcome::Completed);
                let report = attempt.report.as_ref().ok_or("missing Codex report")?;
                assert_eq!(report.outcome(), WorkerOutcome::Completed);
                assert!(report.summary.contains('4'));
                println!("Codex reported the expected result and Bastion confirmed its original turn.");
            } else {
                assert_eq!(attempt.outcome(), WorkerOutcome::Unconfirmed);
                assert!(attempt.report.is_none());
                println!("Offline fixture verified an unconfirmed assignment. No live worker requested.");
            }
            app.close().await;
            return Ok(());
        }
        tokio::time::sleep(DEBUG_FILE_POLL).await;
    }
}

async fn serve(world: &P4World) -> TestResult {
    let paths = world.paths();
    let (listener, devices, credentials, live) = tokio::task::spawn_blocking(move || -> TestResult<_> {
        let codex = std::env::var_os("BASTION_LIVE_CODEX").map(PathBuf::from);
        if let Some(program) = &codex {
            let hub = std::env::current_exe()?.with_file_name("bastion");
            if !program.is_absolute() || !program.is_file() || !hub.is_file() {
                return Err("provide an absolute Codex path and place bastion beside the test executable".into());
            }
            let mut settings: serde_json::Value = serde_json::from_slice(&std::fs::read(paths.settings_file())?)?;
            settings["agent_paths"] = json!({"codex":program});
            std::fs::write(paths.settings_file(), serde_json::to_vec(&settings)?)?;
        }
        let devices = DeviceStore::open(&paths.devices_file())?;
        let mut file = std::fs::OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(paths.cli_token())?;
        writeln!(file, "{}", devices.issue(CLI_DEVICE_ID, "cli")?)?;
        let device_id = new_id();
        let credentials = Credentials {
            token: devices.issue(&device_id, "Test app")?,
            device_id,
            build: BUILD.into(),
        };
        Ok((LocalListener::bind(&paths.socket())?, devices, credentials, codex.is_some()))
    })
    .await??;
    let (_stop, stopping) = watch::channel(false);
    let host = Host {
        name: "Test host".into(),
        build: BUILD.into(),
        devices,
        registry: world.registry.clone(),
        stopping,
    };
    let run = exercise(world, &credentials, live);
    tokio::pin!(run);
    loop {
        tokio::select! {
            result = &mut run => return result,
            connection = listener.accept() => {
                let (rx, tx) = connection?;
                tokio::spawn(conn::serve(rx, tx, "local socket".into(), Via::Local, host.clone()));
            }
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn i4801_checked_draft_tracks_the_worker_report_through_the_app_socket() -> TestResult {
    let world = P4World::new().await;
    let result = tokio::time::timeout(AGENT_INIT_WAIT + HUB_READY_WAIT + PATIENCE, serve(&world)).await;
    world.stop().await;
    result?
}
