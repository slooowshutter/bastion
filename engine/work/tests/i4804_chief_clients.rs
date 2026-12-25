//! Two independently authenticated app devices edit the same Chief work over
//! a local socket and a loopback WebSocket. The Codex thread uses a recording.
mod common;
mod support;

use std::net::SocketAddr;
use std::sync::{Arc, Mutex};

use bastion_core::{BUILD, Paths};
use bastion_net::client::{Client, Credentials};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::DeviceStore;
use bastion_net::local::{self, LocalListener};
use bastion_net::ws;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, command::Body, command_result::Result as Outcome};
use bastion_store::Store;
use common::codex_world::CodexWorld;
use common::engine_world::EngineWorld;
use serde_json::json;
use tokio::sync::watch;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error + Send + Sync>>;

struct Loopback;

impl ws::PeerIdentity for Loopback {
    async fn is_owner(&self, peer: SocketAddr) -> bool {
        peer.ip().is_loopback()
    }
}

async fn credentials(paths: &Paths) -> TestResult<[Credentials; 2]> {
    let file = paths.devices_file();
    tokio::task::spawn_blocking(move || {
        let devices = DeviceStore::open(&file)?;
        let issue = |name| -> TestResult<Credentials> {
            let device_id = new_id();
            let token = devices.issue(&device_id, name)?;
            Ok(Credentials {
                device_id,
                token,
                build: BUILD.into(),
            })
        };
        Ok([issue("Local app")?, issue("Remote app")?])
    })
    .await?
}

async fn connect(world: &EngineWorld, devices: &[Credentials; 2]) -> TestResult<(Client, Client, watch::Sender<bool>)> {
    let paths = Paths::new(world.top.join("root"));
    let socket = paths.socket();
    let (listener, store) = tokio::task::spawn_blocking(move || -> TestResult<_> {
        Ok((LocalListener::bind(&paths.socket())?, DeviceStore::open(&paths.devices_file())?))
    })
    .await??;
    let (stop, stopping) = watch::channel(false);
    let host = Host {
        name: "Chief test host".into(),
        build: BUILD.into(),
        devices: store,
        registry: world.registry.clone(),
        stopping,
    };
    let address = ws::listen_on_loopback_for_tests(Loopback, host.clone()).await?;
    let (app_rx, app_tx) = local::connect(&socket).await?;
    let (rx, tx) = listener.accept().await?;
    tokio::spawn(conn::serve(rx, tx, "local app".into(), Via::Local, host));
    let local = Client::over(app_rx, app_tx, &devices[0]).await?;
    let remote = Client::connect_ws(&format!("ws://{address}{}", ws::SOCKET_PATH), &devices[1]).await?;
    assert_eq!(local.welcome().host_id, remote.welcome().host_id);
    Ok((local, remote, stop))
}

async fn command(app: &mut Client, body: Body) -> TestResult<Outcome> {
    app.command(body).await?.result.ok_or_else(|| "missing command result".into())
}

async fn propose(world: &CodexWorld, app: &mut Client) -> TestResult<pb::ReadChiefWork> {
    let Outcome::Chief(home) = command(app, Body::OpenChief(pb::OpenChief {})).await? else {
        return Err("opening Chief failed".into());
    };
    let chat = pb::CreateChat {
        workspace_id: home.workspace_id,
        agent: "codex".into(),
        ..Default::default()
    };
    let Outcome::Chat(thread) = command(app, Body::CreateChat(chat)).await? else {
        return Err("creating the Chief thread failed".into());
    };
    let prompt = new_id();
    let send = Body::SendPrompt(pb::SendPrompt {
        chat_id: thread.chat_id.clone(),
        prompt_id: prompt.clone(),
        blocks: vec![pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text(
                "Make a CSV sample. Check the format with me first.".into(),
            )),
        }],
        ..Default::default()
    });
    assert!(matches!(command(app, send).await?, Outcome::Prompt(_)));
    world.turns(&thread.chat_id, 1).await;
    let proposal = json!({
        "title": "CSV sample", "requires_worker_reports": true,
        "items": [
            {"number":1, "kind":"task", "said":"Make a CSV sample"},
            {"number":2, "kind":"question_for_owner", "said":"Check the format", "note":"Include headers?"}
        ],
        "lanes": [{
            "title":"Sample", "project_id":world.project.project_id, "agent":"codex",
            "tasks":[{"items":[1], "title":"Make a sample", "kind":"test", "size":"S", "high_risk":false,
                "prompt":"Prepare the CSV sample.", "files":["sample.csv"], "waits_for_item":2}]
        }],
        "requests": [{"title":"CSV sample", "prompts":[prompt], "items":[1,2]}]
    });
    let call = pb::HubCall {
        chat_id: thread.chat_id.clone(),
        message: support::tools_call(json!(1), "propose_plan", proposal).to_string(),
    };
    let Ok(Outcome::HubReply(reply)) = world.run(Body::HubCall(call)).await else {
        return Err("calling propose_plan failed".into());
    };
    let (text, refused) = support::result_text(&serde_json::from_str(&reply.reply)?);
    assert!(!refused, "{text}");
    Ok(pb::ReadChiefWork {
        thread_id: thread.chat_id.clone(),
        chat_id: thread.chat_id,
        prompt_id: prompt,
        ..Default::default()
    })
}

async fn history(app: &mut Client, target: &pb::ReadChiefWork) -> TestResult<pb::ChiefWork> {
    let Outcome::ChiefWork(page) = command(app, Body::ReadChiefWork(target.clone())).await? else {
        return Err("reading Chief history failed".into());
    };
    assert_eq!(page.target.as_ref(), Some(target));
    assert!(!page.cut);
    Ok(page)
}

async fn read_plan(app: &mut Client, id: &str) -> TestResult<pb::Plan> {
    let Outcome::Plan(plan) = command(app, Body::ReadPlan(pb::ReadPlan { plan_id: id.into() })).await? else {
        return Err("the original plan disappeared".into());
    };
    Ok(plan)
}

fn answer(plan: &pb::Plan, text: &str) -> Body {
    Body::ChangeReportedPlan(pb::ChangeReportedPlan {
        change: Some(pb::ChangePlan {
            plan_id: plan.plan_id.clone(),
            change: Some(pb::change_plan::Change::Answer(pb::PlanAnswer {
                number: plan.items[1].number,
                answer: text.into(),
            })),
        }),
        work_revision: plan.work_revision.clone(),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn i4804_two_clients_reconcile_conflicting_corrections_after_restart() -> TestResult {
    let mut world = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
    let paths = Paths::new(world.w.top.join("root"));
    let devices = credentials(&paths).await?;
    let (mut local, mut remote, stop) = connect(&world.w, &devices).await?;
    let target = propose(&world, &mut local).await?;
    let first = history(&mut local, &target).await?;
    let other = history(&mut remote, &target).await?;
    assert_eq!(first.work, other.work);
    assert_eq!(first.requests, other.requests);
    assert_eq!(first.selection_revision, other.selection_revision);
    assert_eq!(first.requests.len(), 1);
    assert_eq!(first.work.len(), 2);

    let detach = |page: &pb::ChiefWork, kind| -> TestResult<Body> {
        let request = &page.requests[0];
        let link = request.links.iter().find(|link| link.kind() == kind).ok_or("missing link")?;
        Ok(Body::ChangeChiefRequest(pb::ChangeChiefRequest {
            target: page.target.clone(),
            selection_revision: page.selection_revision.clone(),
            request_id: request.request_id.clone(),
            revision: request.revision.clone(),
            edit: pb::ChiefRequestEdit::Detach as i32,
            link: Some(link.clone()),
            ..Default::default()
        }))
    };
    let a = detach(&first, pb::ChiefLinkKind::Task)?;
    let b = detach(&other, pb::ChiefLinkKind::Question)?;
    let (left, right) = tokio::join!(command(&mut local, a.clone()), command(&mut remote, b.clone()));
    let (saved, rejected, stale, remaining) = match (left?, right?) {
        (Outcome::ChiefWork(saved), Outcome::Error(error)) => (saved, error, b, pb::ChiefLinkKind::Question),
        (Outcome::Error(error), Outcome::ChiefWork(saved)) => (saved, error, a, pb::ChiefLinkKind::Task),
        _ => return Err("exactly one correction must win".into()),
    };
    assert_eq!(rejected.code(), pb::ErrorCode::FailedPrecondition);
    assert_ne!(saved.selection_revision, first.selection_revision);
    assert_eq!(saved.work.len(), 1);
    assert_eq!(saved.work[0].link.as_ref().map(|link| link.kind()), Some(remaining));
    let plan_id = saved.work[0].link.as_ref().ok_or("missing assignment")?.plan_id.clone();
    stop.send(true)?;
    drop((local, remote));

    // EngineWorld normally reuses a live SQLite connection. Make the new
    // engine and both authenticated sessions start from persisted records.
    let reopened = tokio::task::spawn_blocking(move || Store::open_same_version(&paths.store())).await??;
    world.w.store = Arc::new(Mutex::new(reopened));
    world.w.restart(true).await;
    let (mut local, mut remote, stop) = connect(&world.w, &devices).await?;
    assert!(matches!(command(&mut remote, stale).await?, Outcome::Error(error) if error.code() == pb::ErrorCode::FailedPrecondition));
    for app in [&mut local, &mut remote] {
        let current = history(app, &target).await?;
        assert_eq!(current.requests, saved.requests);
        assert_eq!(current.work, saved.work);
        assert_eq!(current.selection_revision, saved.selection_revision);
    }

    // Correcting history did not answer the question or start the work.
    let here = read_plan(&mut local, &plan_id).await?;
    let there = read_plan(&mut remote, &plan_id).await?;
    assert_eq!(here, there);
    assert_eq!(here.state(), pb::PlanState::Proposed);
    assert!(here.lanes[0].tasks[0].attempt.is_none());
    assert!(here.items[1].answer.is_empty());
    let (left, right) = tokio::join!(
        command(&mut local, answer(&here, "Yes")),
        command(&mut remote, answer(&there, "No"))
    );
    let (answered, rejected, expected) = match (left?, right?) {
        (Outcome::Plan(plan), Outcome::Error(error)) => (plan, error, "Yes"),
        (Outcome::Error(error), Outcome::Plan(plan)) => (plan, error, "No"),
        _ => return Err("exactly one answer must win".into()),
    };
    assert_eq!(rejected.code(), pb::ErrorCode::FailedPrecondition);
    assert_ne!(answered.work_revision, here.work_revision);
    assert_eq!(answered.items[1].answer, expected);
    for app in [&mut local, &mut remote] {
        assert_eq!(read_plan(app, &plan_id).await?, answered);
    }
    stop.send(true)?;
    world.w.engine.stop_agents().await;
    world.w.registry.shutdown().await;
    Ok(())
}
