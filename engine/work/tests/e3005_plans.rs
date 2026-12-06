//! Card E3005: Chief's tools of a plan and the commands of a plan, through a
//! real engine (CONTRACTS-30.md 8.1, 8.2 and 8.4). A thread is a chat of
//! Chief's workspace with the stand-in `claude` of the acceptance tests, and
//! a test calls the hub of the thread as its agent would. The plan is the
//! ten things of `docs/TODO.md` 93.8, as `propose_plan` gets them.
//!
//! No test here looks at a lane after its plan started: from there the
//! runner (card E3006) moves it.

mod common;

use std::cell::Cell;
use std::time::Duration;

use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::change_plan::Change;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_store::ProjectRow;
use common::claude_world::ClaudeWorld;
use common::engine_world::EngineWorld;
use serde_json::{Value, json};

/// The plan of `docs/TODO.md` 93.8, as the arguments of `propose_plan`.
const TEN_THINGS: &str = include_str!("data/e3005_ten_things.json");

/// The ID of the project in that file.
const PROJECT: &str = "5a1f2c3d-4b5e-4f60-8a7b-9c0d1e2f3a4b";

/// 8.1: what `start_plan` answers Chief with no yes of the owner.
const NOT_SEEN: &str = "The owner has not seen this version. Show it and wait for his yes.";

const COST: &str = "3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer.";

/// A host with the git project `demo`, Chief's project, and one thread.
struct Thread {
    c: ClaudeWorld,
    chat_id: String,
    /// Chief's project and its workspace.
    chief: (String, String),
    /// The turns of the thread that ended.
    turns: Cell<usize>,
}

impl Thread {
    async fn new() -> Thread {
        let c = ClaudeWorld::new().await;
        let chief = chief_project(&c.c.w);
        let chat_id = c.claude_chat_in(&chief.1).await.chat_id;
        Thread {
            c,
            chat_id,
            chief,
            turns: Cell::new(0),
        }
    }

    fn w(&self) -> &EngineWorld {
        &self.c.c.w
    }

    /// One message of the agent of a chat to its hub, and the reply.
    async fn hub(&self, chat_id: &str, message: Value) -> Value {
        let call = Body::HubCall(pb::HubCall {
            chat_id: chat_id.to_string(),
            message: message.to_string(),
        });
        match self.w().run(call).await {
            Ok(Outcome::HubReply(reply)) => serde_json::from_str(&reply.reply).expect("JSON"),
            other => panic!("hub_call: {other:?}"),
        }
    }

    /// One call of a tool by the agent of a chat: the text of the answer,
    /// and whether it is an error of the tool.
    async fn tool_of(&self, chat_id: &str, name: &str, arguments: &Value) -> (String, bool) {
        let call = json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}});
        let reply = self.hub(chat_id, call).await;
        let text = reply["result"]["content"][0]["text"].as_str();
        let text = text.unwrap_or_else(|| panic!("no text in {reply}")).to_string();
        (text, reply["result"]["isError"].as_bool().expect("isError"))
    }

    /// A call of the thread that answers.
    async fn ok(&self, name: &str, arguments: &Value) -> String {
        let (text, is_error) = self.tool_of(&self.chat_id, name, arguments).await;
        assert!(!is_error, "{name}: {text}");
        text
    }

    /// A call of the thread that is refused: the text of the tool error.
    async fn refused(&self, name: &str, arguments: &Value) -> String {
        let (text, is_error) = self.tool_of(&self.chat_id, name, arguments).await;
        assert!(is_error, "{name}: {text}");
        text
    }

    /// The ten things for the project `demo` of this host.
    fn ten_things(&self) -> Value {
        serde_json::from_str(&TEN_THINGS.replace(PROJECT, &self.c.c.project.project_id)).expect("JSON")
    }

    /// The owner writes in the thread from an app, and Chief gets it: the
    /// turn of his prompt ended. The clock of the engine counts
    /// milliseconds: he writes in a later one than the last change of a plan.
    async fn owner_says(&self, words: &str) {
        tokio::time::sleep(Duration::from_millis(5)).await;
        self.c.c.send(&self.chat_id, words).await;
        self.turns.set(self.turns.get() + 1);
        self.c.c.turns(&self.chat_id, self.turns.get()).await;
    }

    fn plans(&self) -> Vec<pb::Plan> {
        self.w().store.lock().expect("lock").plans(10).expect("read")
    }

    fn stored(&self, plan_id: &str) -> pb::Plan {
        let plan = self.w().store.lock().expect("lock").plan(plan_id).expect("read");
        plan.expect("the plan")
    }

    /// A command that answers `plan`.
    async fn plan(&self, body: Body) -> Result<pb::Plan, pb::Error> {
        match self.w().run(body).await {
            Ok(Outcome::Plan(plan)) => Ok(plan),
            Ok(other) => panic!("not a plan: {other:?}"),
            Err(error) => Err(error),
        }
    }

    async fn ideas(&self) -> Vec<pb::Idea> {
        match self.w().run(Body::ListIdeas(pb::ListIdeas {})).await {
            Ok(Outcome::Ideas(list)) => list.ideas,
            other => panic!("list_ideas: {other:?}"),
        }
    }

    fn snapshot_plans(&self) -> Vec<pb::Plan> {
        self.w().registry.host_snapshot().plans
    }
}

/// Chief's project and its one workspace, as `open_chief` makes them: a
/// plain folder `<root>/chief` with `chief` set. The answer: their IDs.
fn chief_project(w: &EngineWorld) -> (String, String) {
    let folder = w.top.join("root/chief");
    std::fs::create_dir_all(&folder).expect("Chief's folder");
    let store = w.store.lock().expect("lock");
    let project = ProjectRow {
        project_id: new_id(),
        name: "Chief".into(),
        organization_id: store.first_organization_id().expect("the organization"),
        kind: pb::ProjectKind::Folder,
        origin_url: String::new(),
        main_path: folder.to_string_lossy().into_owned(),
        settings: pb::ProjectSettings::default(),
        branch_prefix: String::new(),
        created_ms: 9_000,
        chief: true,
    };
    store.insert_project(&project).expect("Chief's project");
    let workspace = pb::Workspace {
        workspace_id: new_id(),
        project_id: project.project_id.clone(),
        name: "Chief".into(),
        state: pb::WorkspaceState::Ready as i32,
        created_ms: 9_000,
        ..Default::default()
    };
    store.insert_workspace(&workspace).expect("its workspace");
    (project.project_id, workspace.workspace_id)
}

fn named(plan: &pb::Plan) -> Value {
    json!({"plan": plan.plan_id})
}

fn change(plan: &pb::Plan, change: Change) -> Body {
    Body::ChangePlan(pb::ChangePlan {
        plan_id: plan.plan_id.clone(),
        change: Some(change),
    })
}

fn ended(lane: &pb::PlanLane) -> bool {
    use pb::PlanLaneState::{Dropped, Failed, Merged, Stopped};
    matches!(lane.state(), Merged | Failed | Stopped | Dropped)
}

#[tokio::test(flavor = "multi_thread")]
async fn e3005_the_ten_things_from_the_proposal_to_the_stop() {
    let t = Thread::new().await;

    // The five tools of a thread, in the order of 8.1; only `read_plan` only reads.
    let listed = t.hub(&t.chat_id, json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})).await;
    let tools = listed["result"]["tools"].as_array().expect("the tools");
    let names: Vec<&str> = tools.iter().map(|tool| tool["name"].as_str().expect("a name")).collect();
    let first = names.iter().position(|name| *name == "propose_plan").expect("propose_plan");
    assert_eq!(
        names[first..first + 5],
        ["propose_plan", "change_plan", "read_plan", "start_plan", "stop_plan"]
    );
    for tool in &tools[first..first + 5] {
        let read_only = tool["annotations"]["readOnlyHint"].as_bool().unwrap_or(false);
        assert_eq!(read_only, tool["name"] == "read_plan", "{}", tool["name"]);
        assert_eq!(tool["inputSchema"]["additionalProperties"], json!(false));
    }
    assert_eq!(tools[first]["inputSchema"]["required"], json!(["title", "items", "lanes"]));
    // A chat of a workspace has none of them.
    let other = t.c.claude_chat().await;
    let call = json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "propose_plan", "arguments": t.ten_things()}});
    let reply = t.hub(&other.chat_id, call).await;
    assert_eq!(reply["error"]["message"].as_str(), Some("unknown tool propose_plan"));
    assert!(t.plans().is_empty());

    // `propose_plan`: checked, stored PROPOSED, published, and the answer.
    let mut host = t.w().registry.subscribe_host().events;
    let proposed = t.ok("propose_plan", &t.ten_things()).await;
    let plan = t.plans().remove(0);
    assert_eq!(
        proposed,
        format!(
            "Proposed: plan {}, \"Ten things from the walk\".\ncost: {COST}\n\nThe check changed:\n- \"Small fixes: Settings, the Run button, Talks\" got a step where the owner tests: it has a task that he can see.\n- \"An idea starts a workspace and shows where it is\" got a step where the owner tests: it has a task that he can see.\n- \"Share from Instagram into an idea\" got a step where the owner tests: it has a task that he can see.\n\nThe owner has not answered 9: he answers on the plan, in the app.\nNothing runs before the owner's yes. Tell him what the plan holds and wait: he starts it in the app, or he says yes here and you call start_plan. read_plan prints the plan with the IDs of its lanes and its tasks.",
            plan.plan_id
        )
    );
    assert_eq!(
        (plan.state(), plan.thread_id.as_str()),
        (pb::PlanState::Proposed, t.chat_id.as_str())
    );
    assert_eq!((plan.title.as_str(), plan.cost.as_str()), ("Ten things from the walk", COST));
    assert!(plan.created_ms > 0 && plan.changed_ms == plan.created_ms && plan.started_ms == 0);
    assert_eq!((plan.items.len(), plan.lanes.len()), (10, 3));
    assert!(is_valid_id(&plan.plan_id));
    for lane in &plan.lanes {
        assert!(is_valid_id(&lane.lane_id) && lane.tasks.iter().all(|task| is_valid_id(&task.task_id)));
        assert_eq!(lane.project_id, t.c.c.project.project_id);
        assert_eq!(lane.state(), pb::PlanLaneState::Waiting);
    }
    assert_eq!(t.snapshot_plans(), std::slice::from_ref(&plan));
    let mut upserted = Vec::new();
    while let Ok((_, event)) = host.try_recv() {
        upserted.extend(match event {
            Event::PlanUpserted(plan) => Some(plan),
            _ => None,
        });
    }
    assert_eq!(upserted, std::slice::from_ref(&plan));

    // `read_plan`, the tool: the plan as text, with the IDs that the engine gave.
    let text = t.ok("read_plan", &named(&plan)).await;
    let head = format!(
        "Plan: Ten things from the walk\n  plan: {} · state: proposed\n  cost: {COST}\n\nItems:\n  1 · task · \"In Settings it says Recieve, fix that\"\n",
        plan.plan_id
    );
    assert!(text.starts_with(&head), "{text}");
    for lane in &plan.lanes {
        let lane_head = format!(
            "\n\nLane: {}\n  lane_id: {} · state: waiting\n  project_id: {} (demo)\n",
            lane.title, lane.lane_id, lane.project_id
        );
        assert!(text.contains(&lane_head), "{lane_head}{text}");
        for task in &lane.tasks {
            let task_head = format!("\n  - title: {}\n    task_id: {} · state: waiting\n", task.title, task.task_id);
            assert!(text.contains(&task_head), "{task_head}{text}");
        }
    }
    assert!(
        text.ends_with("\n  steps: review by codex (waiting), owner_test (waiting)"),
        "{text}"
    );
    // `read_plan` and `list_plans`, the commands.
    let read = |plan_id: &str| {
        Body::ReadPlan(pb::ReadPlan {
            plan_id: plan_id.to_string(),
        })
    };
    assert_eq!(t.plan(read(&plan.plan_id)).await, Ok(plan.clone()));
    assert_eq!(t.plan(read(&new_id())).await.expect_err("unknown").code, ErrorCode::NotFound as i32);
    match t.w().run(Body::ListPlans(pb::ListPlans {})).await {
        Ok(Outcome::Plans(list)) => assert_eq!(list.plans, std::slice::from_ref(&plan)),
        other => panic!("list_plans: {other:?}"),
    }

    // One lane stopped before the start: the owner does not want it.
    let lane = &plan.lanes[1];
    let stop_lane = json!({"plan": plan.plan_id, "lane": lane.lane_id});
    assert_eq!(
        t.ok("stop_plan", &stop_lane).await,
        format!(
            "Stopped: the lane \"An idea starts a workspace and shows where it is\" of plan {}. A turn that ran there is interrupted, and the workspaces stay.",
            plan.plan_id
        )
    );
    let stopped = t.stored(&plan.plan_id);
    assert_eq!(stopped.lanes[1].state(), pb::PlanLaneState::Stopped);
    assert_eq!((stopped.state(), stopped.changed_ms), (pb::PlanState::Proposed, plan.changed_ms));
    assert_eq!(t.snapshot_plans(), std::slice::from_ref(&stopped));
    assert_eq!(
        t.refused("stop_plan", &stop_lane).await,
        "Nothing is stopped: this lane is stopped already."
    );
    let nowhere = json!({"plan": plan.plan_id, "lane": "nowhere"});
    assert_eq!(
        t.refused("stop_plan", &nowhere).await,
        "No lane nowhere in this plan. read_plan prints its lanes."
    );

    // 8.4: no idea before the yes. `start_plan` without it is refused.
    assert!(t.ideas().await.is_empty());
    assert_eq!(t.refused("start_plan", &named(&plan)).await, NOT_SEEN);
    assert!(t.ideas().await.is_empty());
    assert_eq!(t.stored(&plan.plan_id), stopped);
    // The owner says yes in the thread: it starts, and the idea is saved.
    t.owner_says("Yes, go.").await;
    assert_eq!(
        t.ok("start_plan", &named(&plan)).await,
        format!(
            "Started: plan {}, \"Ten things from the walk\". 1 idea is saved to Ideas. The engine runs it with no help. You are woken when a lane fails, when a review says stop and when the plan ends.",
            plan.plan_id
        )
    );
    let running = t.stored(&plan.plan_id);
    assert_eq!(running.state(), pb::PlanState::Running);
    assert!(running.started_ms >= plan.changed_ms && running.changed_ms == plan.changed_ms);
    let ideas = t.ideas().await;
    assert_eq!(ideas.len(), 1, "{ideas:?}");
    assert_eq!(
        (ideas[0].title.as_str(), ideas[0].source.as_str()),
        ("Maybe one day Bastion in the car", "typed")
    );
    assert_eq!(running.items[6].idea_id, ideas[0].idea_id);
    assert!(running.items.iter().filter(|item| !item.idea_id.is_empty()).count() == 1);
    // A second start has nothing to approve, and saves no second idea.
    assert_eq!(
        t.refused("start_plan", &named(&plan)).await,
        "Nothing starts: this plan runs, and the owner said yes to this version."
    );
    assert_eq!(t.ideas().await.len(), 1);

    // `stop_plan` with no lane: every lane ended, the plan is STOPPED and leaves the snapshot.
    let answer = t.ok("stop_plan", &named(&plan)).await;
    let begins = format!("Stopped: plan {}, \"Ten things from the walk\"", plan.plan_id);
    assert!(answer.starts_with(&begins), "{answer}");
    let over = t.stored(&plan.plan_id);
    assert!(over.state() == pb::PlanState::Stopped && over.ended_ms >= over.started_ms);
    assert!(over.lanes.iter().all(ended), "{over:?}");
    assert!(t.snapshot_plans().is_empty());
    assert_eq!(t.plans().len(), 1, "it stays in the list");
    let text = t.ok("read_plan", &named(&plan)).await;
    assert!(text.contains(&format!("  plan: {} · state: stopped\n", plan.plan_id)), "{text}");
    assert_eq!(
        t.refused("stop_plan", &named(&plan)).await,
        "Nothing is stopped: this plan is stopped already."
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e3005_the_owner_changes_a_plan_by_hand_and_starts_it() {
    let t = Thread::new().await;
    t.owner_says("Do these ten things.").await;
    t.ok("propose_plan", &t.ten_things()).await;
    let plan = t.plans().remove(0);
    t.owner_says("Show me.").await;

    // The last task of a lane dropped: the lane is dropped.
    let only = plan.lanes[2].tasks[0].task_id.clone();
    let dropped = t.plan(change(&plan, Change::DropTaskId(only.clone()))).await.expect("dropped");
    assert_eq!(dropped.lanes[2].tasks[0].state(), pb::PlanTaskState::Dropped);
    assert_eq!(dropped.lanes[2].state(), pb::PlanLaneState::Dropped);
    assert_eq!(dropped.cost, "2 workspaces, 2 at once, 2 PRs. 6 tasks. 1 waits for your answer.");
    assert!(dropped.changed_ms >= plan.changed_ms);
    assert_eq!(t.stored(&plan.plan_id), dropped);
    assert_eq!(t.snapshot_plans(), std::slice::from_ref(&dropped));
    // A second time changes nothing.
    assert_eq!(t.plan(change(&plan, Change::DropTaskId(only))).await, Ok(dropped.clone()));
    let unknown = t.plan(change(&plan, Change::DropTaskId(new_id()))).await;
    assert_eq!(unknown.expect_err("unknown").code, ErrorCode::NotFound as i32);

    // A step switched off, and on again.
    let switch = |on: bool| {
        let switch = pb::PlanStepSwitch {
            lane_id: plan.lanes[1].lane_id.clone(),
            kind: pb::PlanStepKind::OwnerTest as i32,
            on,
        };
        change(&plan, Change::Step(switch))
    };
    let off = t.plan(switch(false)).await.expect("switched");
    assert_eq!(off.lanes[1].steps[0].state(), pb::PlanStepState::Off);
    let on = t.plan(switch(true)).await.expect("switched");
    assert_eq!(on.lanes[1].steps[0].state(), pb::PlanStepState::Waiting);
    let off = t.plan(switch(false)).await.expect("switched");
    // A step that the lane does not have.
    let none = pb::PlanStepSwitch {
        lane_id: plan.lanes[1].lane_id.clone(),
        kind: pb::PlanStepKind::Review as i32,
        on: false,
    };
    let none = t.plan(change(&plan, Change::Step(none))).await;
    assert_eq!(none.expect_err("no review").code, ErrorCode::NotFound as i32);

    // A question answered: nothing waits for the owner any more.
    let answer = pb::PlanAnswer {
        number: 9,
        answer: "The Run button.".into(),
    };
    let answered = t.plan(change(&plan, Change::Answer(answer))).await.expect("answered");
    assert_eq!(answered.items[8].answer, "The Run button.");
    assert_eq!(answered.cost, "2 workspaces, 2 at once, 2 PRs. 6 tasks.");
    assert!(answered.changed_ms >= off.changed_ms);
    let task = pb::PlanAnswer {
        number: 1,
        answer: "Yes.".into(),
    };
    let task = t.plan(change(&plan, Change::Answer(task))).await;
    assert_eq!(task.expect_err("no question").code, ErrorCode::InvalidArgument as i32);
    // What Chief reads of it.
    let text = t.ok("read_plan", &named(&plan)).await;
    for line in [
        "  cost: 2 workspaces, 2 at once, 2 PRs. 6 tasks.".to_string(),
        "      answer: \"The Run button.\"".to_string(),
        format!("  lane_id: {} · state: dropped", plan.lanes[2].lane_id),
        format!("    task_id: {} · state: dropped", plan.lanes[2].tasks[0].task_id),
        "  steps: owner_test (off)".to_string(),
    ] {
        assert!(text.lines().any(|found| found == line), "{line}\n{text}");
    }

    // The owner wrote before he changed the plan: Chief cannot start this version for him.
    assert_eq!(t.refused("start_plan", &named(&plan)).await, NOT_SEEN);
    assert!(t.ideas().await.is_empty());
    // His click is the yes: RUNNING, and the idea is saved.
    let start = || {
        Body::StartPlan(pb::StartPlan {
            plan_id: plan.plan_id.clone(),
        })
    };
    let started = t.plan(start()).await.expect("started");
    assert_eq!(started.state(), pb::PlanState::Running);
    assert!(started.started_ms >= answered.changed_ms && started.changed_ms == answered.changed_ms);
    let ideas = t.ideas().await;
    assert_eq!(ideas.len(), 1);
    assert_eq!(started.items[6].idea_id, ideas[0].idea_id);
    assert_eq!(started.lanes, answered.lanes, "the start changes no lane");
    assert_eq!(t.plan(start()).await.expect_err("twice").code, ErrorCode::FailedPrecondition as i32);
    assert_eq!(t.ideas().await.len(), 1);

    // The whole plan stopped.
    let stop = || {
        Body::StopPlan(pb::StopPlan {
            plan_id: plan.plan_id.clone(),
            lane_id: String::new(),
        })
    };
    let stopped = t.plan(stop()).await.expect("stopped");
    assert!(stopped.state() == pb::PlanState::Stopped && stopped.ended_ms >= stopped.started_ms);
    assert!(stopped.lanes.iter().all(ended));
    assert_eq!(stopped.lanes[2].state(), pb::PlanLaneState::Dropped, "a dropped lane stays dropped");
    assert!(t.snapshot_plans().is_empty());
    // A plan that ended does not change, start or stop.
    let late = pb::PlanAnswer {
        number: 9,
        answer: "The accent.".into(),
    };
    for body in [change(&plan, Change::Answer(late)), start(), stop()] {
        assert_eq!(t.plan(body).await.expect_err("ended").code, ErrorCode::FailedPrecondition as i32);
    }
    let unknown = Body::StartPlan(pb::StartPlan { plan_id: new_id() });
    assert_eq!(t.plan(unknown).await.expect_err("unknown").code, ErrorCode::NotFound as i32);
}

#[tokio::test(flavor = "multi_thread")]
async fn e3005_chief_changes_a_plan_and_the_owner_says_yes_again() {
    let t = Thread::new().await;
    t.owner_says("Do these ten things.").await;

    // What the schema or the check refuses is an error text, and nothing is stored.
    let wrong = |change: &dyn Fn(&mut Value)| {
        let mut arguments = t.ten_things();
        change(&mut arguments);
        arguments
    };
    let size = wrong(&|plan| plan["lanes"][1]["tasks"][0]["size"] = json!("XL"));
    assert_eq!(t.refused("propose_plan", &size).await, "lanes[1].tasks[0].size must be S, M or L.");
    let state = wrong(&|plan| plan["lanes"][0]["workspace_id"] = json!("w"));
    assert!(
        t.refused("propose_plan", &state)
            .await
            .starts_with("lanes[0].workspace_id is not a field here."),
        "no ID of a workspace"
    );
    let lost = wrong(&|plan| drop(plan["lanes"][1]["tasks"].as_array_mut().expect("tasks").remove(0)));
    assert_eq!(t.refused("propose_plan", &lost).await, "item 4 is in no task.");
    let nowhere = wrong(&|plan| plan["lanes"][0]["project_id"] = json!("nowhere"));
    assert_eq!(
        t.refused("propose_plan", &nowhere).await,
        "lanes[0].project_id: No project nowhere. Call overview for the IDs."
    );
    let own = wrong(&|plan| plan["lanes"][0]["project_id"] = json!(t.chief.0));
    assert_eq!(
        t.refused("propose_plan", &own).await,
        "lanes[0].project_id is your own project: a lane works in a project of the owner."
    );
    let agent = wrong(&|plan| plan["lanes"][2]["steps"][0]["agent"] = json!("gemini"));
    assert!(
        t.refused("propose_plan", &agent)
            .await
            .starts_with("lanes[2].steps[0].agent: no agent gemini. The agents: "),
        "an agent that the host does not have"
    );
    assert!(t.plans().is_empty());

    t.ok("propose_plan", &t.ten_things()).await;
    let plan = t.plans().remove(0);
    t.owner_says("Yes. And also fix the padding of the sidebar.").await;

    // Chief sends the plan again with an eleventh thing in the queue. The
    // queue comes with its `lane_id` and its tasks with their `task_id`.
    let mut arguments = t.ten_things();
    arguments["plan"] = json!(plan.plan_id);
    arguments["title"] = json!("Eleven things from the walk");
    let items = arguments["items"].as_array_mut().expect("items");
    items.push(json!({"number": 11, "said": "Also fix the padding of the sidebar", "kind": "task"}));
    arguments["lanes"][0]["lane_id"] = json!(plan.lanes[0].lane_id);
    for (at, task) in plan.lanes[0].tasks.iter().enumerate() {
        arguments["lanes"][0]["tasks"][at]["task_id"] = json!(task.task_id);
    }
    let tasks = arguments["lanes"][0]["tasks"].as_array_mut().expect("tasks");
    tasks.push(json!({
        "items": [11],
        "title": "Sidebar padding",
        "kind": "style",
        "size": "S",
        "high_risk": false,
        "prompt": "The rows of the Settings sidebar sit too close to its edge. Give them the padding of the other sidebars.",
        "files": ["apple/MacApp/Sources/BastionApp/Settings/SettingsSidebar.swift"],
    }));
    let changed = t.ok("change_plan", &arguments).await;
    assert_eq!(
        changed,
        format!(
            "Changed: plan {}, \"Eleven things from the walk\".\ncost: 3 workspaces, 3 at once, 3 PRs. 8 tasks. 1 waits for your answer.\n\nThe check changed:\n- \"An idea starts a workspace and shows where it is\" got a step where the owner tests: it has a task that he can see.\n- \"Share from Instagram into an idea\" got a step where the owner tests: it has a task that he can see.\n\nThe owner has not answered 9: he answers on the plan, in the app.\nThe owner has not seen this version. Tell him what changed and wait for his yes.",
            plan.plan_id
        )
    );
    let after = t.plans().remove(0);
    assert_eq!(t.plans().len(), 1, "the plan is replaced");
    assert_eq!(
        (after.plan_id.as_str(), after.state()),
        (plan.plan_id.as_str(), pb::PlanState::Proposed)
    );
    assert_eq!((after.created_ms, after.thread_id.as_str()), (plan.created_ms, t.chat_id.as_str()));
    assert!(after.changed_ms > plan.changed_ms);
    assert_eq!(after.lanes[0].lane_id, plan.lanes[0].lane_id);
    assert_eq!(after.lanes[0].tasks.len(), 5);
    for (kept, before) in after.lanes[0].tasks.iter().zip(&plan.lanes[0].tasks) {
        assert_eq!(kept.task_id, before.task_id);
    }
    assert_ne!(
        after.lanes[1].lane_id, plan.lanes[1].lane_id,
        "a lane that came with Chief's key is new"
    );
    assert_eq!(t.snapshot_plans(), std::slice::from_ref(&after));

    // The owner's yes was for the version before: a new one is needed.
    assert_eq!(t.refused("start_plan", &named(&plan)).await, NOT_SEEN);
    t.owner_says("Yes.").await;

    // Another thread reads the plan, and neither changes nor starts it.
    let second = t.c.claude_chat_in(&t.chief.1).await.chat_id;
    let other_thread = "This plan is of another thread: only the thread that proposed a plan changes or starts it.";
    let (text, is_error) = t.tool_of(&second, "read_plan", &named(&plan)).await;
    assert!(!is_error && text.starts_with("Plan: Eleven things from the walk\n"), "{text}");
    for (tool, arguments) in [("change_plan", &arguments), ("start_plan", &named(&plan))] {
        assert_eq!(
            t.tool_of(&second, tool, arguments).await,
            (other_thread.to_string(), true),
            "{tool}"
        );
    }
    assert_eq!(t.stored(&plan.plan_id), after);
    // A plan that no ID names.
    let nothing = json!({"plan": "nothing"});
    for tool in ["read_plan", "start_plan", "stop_plan"] {
        assert_eq!(
            t.refused(tool, &nothing).await,
            "No plan nothing. Call overview for the IDs.",
            "{tool}"
        );
    }
    let mut unknown = arguments.clone();
    unknown["plan"] = json!("nothing");
    assert_eq!(
        t.refused("change_plan", &unknown).await,
        "No plan nothing. Call overview for the IDs."
    );

    // A plan that runs with the owner's yes, as the runner would leave it:
    // its queue is merged, and its idea was saved at the start. The engine
    // did not start it, so no runner moves it under this test.
    let mut running = after.clone();
    running.state = pb::PlanState::Running as i32;
    running.started_ms = running.changed_ms;
    running.lanes[0].state = pb::PlanLaneState::Merged as i32;
    running.lanes[0]
        .tasks
        .iter_mut()
        .for_each(|task| task.state = pb::PlanTaskState::Done as i32);
    running.items[6].idea_id = new_id();
    t.w().store.lock().expect("lock").put_plan(&running).expect("put");
    // What Chief sends back: every lane with its `lane_id`, as `read_plan` prints it.
    for (at, lane) in running.lanes.iter().enumerate() {
        arguments["lanes"][at]["lane_id"] = json!(lane.lane_id);
        arguments["lanes"][at]["steps"] = lane
            .steps
            .iter()
            .map(|step| match step.kind() {
                pb::PlanStepKind::Review => json!({"kind": "review", "agent": step.agent}),
                _ => json!({"kind": "owner_test"}),
            })
            .collect();
    }
    // The lane that started comes back changed, or does not come back.
    let must = "\"Small fixes: Settings, the Run button, Talks\" is merged and must come back as it is. Only a lane that waits can change or be left out. read_plan prints the plan.";
    let mut touched = arguments.clone();
    touched["lanes"][0]["tasks"][1]["prompt"] = json!("Make the Run button green.");
    assert_eq!(
        t.refused("change_plan", &touched).await,
        format!("lanes[0].tasks[1].prompt is not as the plan has it: {must}")
    );
    let mut without = arguments.clone();
    without["lanes"].as_array_mut().expect("lanes").remove(0);
    assert_eq!(
        t.refused("change_plan", &without).await,
        format!("No lane has the lane_id {}: {must}", running.lanes[0].lane_id)
    );
    assert_eq!(t.stored(&plan.plan_id), running, "a change that is refused changes nothing");

    // Chief changes a lane that waits, and adds an idea. The plan runs on,
    // and the owner's yes was for the version before: this one is not
    // approved, so the runner starts none of its lanes.
    arguments["lanes"][1]["tasks"][1]["prompt"] = json!("Show a badge on each idea, in the list only.");
    let items = arguments["items"].as_array_mut().expect("items");
    items.push(json!({"number": 12, "said": "Bastion on a watch", "kind": "idea"}));
    let changed = t.ok("change_plan", &arguments).await;
    assert!(
        changed.ends_with("\n\nThe check changed nothing.\n\nThe owner has not answered 9: he answers on the plan, in the app.\nThe lanes that did not start wait for the owner's yes to this version. Show him the change and wait."),
        "{changed}"
    );
    // The runner (card E3006) steps the plan on this change: each lane that
    // did not start says why it waits (8.1). The plan as it leaves it.
    let yes_to_change = |plan: &pb::Plan| plan.lanes[1..].iter().all(|lane| lane.waits == "waits for your yes to the change");
    let deadline = std::time::Instant::now() + common::engine_world::PATIENCE;
    while !yes_to_change(&t.stored(&plan.plan_id)) {
        assert!(
            std::time::Instant::now() < deadline,
            "the lanes never waited for the yes: {:#?}",
            t.stored(&plan.plan_id).lanes
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    let waiting = t.stored(&plan.plan_id);
    assert_eq!(waiting.state(), pb::PlanState::Running);
    assert!(waiting.started_ms == running.started_ms && waiting.changed_ms > waiting.started_ms);
    assert_eq!(waiting.lanes[0], running.lanes[0], "the lane that started is untouched");
    assert_eq!(waiting.lanes[1].tasks[1].prompt, "Show a badge on each idea, in the list only.");
    assert_eq!(waiting.lanes[1].state(), pb::PlanLaneState::Waiting);
    // 8.4: the idea is not saved at the change.
    assert_eq!(waiting.items[11].idea_id, "");
    assert!(t.ideas().await.is_empty());
    let text = t.ok("read_plan", &named(&plan)).await;
    assert!(
        text.contains("· state: running\n  The owner has not said yes to this version: the lanes that did not start wait for it.\n"),
        "{text}"
    );

    // Chief cannot say yes for him: the owner wrote nothing since the change.
    assert_eq!(t.refused("start_plan", &named(&plan)).await, NOT_SEEN);
    assert_eq!(t.stored(&plan.plan_id), waiting);
    // He says yes to the change: approved from now, and the idea is saved.
    t.owner_says("Yes, with the watch.").await;
    assert_eq!(
        t.ok("start_plan", &named(&plan)).await,
        format!(
            "Approved: plan {}, \"Eleven things from the walk\". 1 idea is saved to Ideas. The owner said yes to this version: its lanes that waited for it start.",
            plan.plan_id
        )
    );
    let approved = t.stored(&plan.plan_id);
    assert!(approved.started_ms >= approved.changed_ms && approved.changed_ms == waiting.changed_ms);
    let ideas = t.ideas().await;
    assert_eq!(ideas.len(), 1, "{ideas:?}");
    assert_eq!(ideas[0].title, "Bastion on a watch");
    assert_eq!(approved.items[11].idea_id, ideas[0].idea_id);
    assert_eq!(approved.items[6].idea_id, running.items[6].idea_id, "an idea is saved once");
    // A second yes has nothing to approve.
    assert_eq!(
        t.refused("start_plan", &named(&plan)).await,
        "Nothing starts: this plan runs, and the owner said yes to this version."
    );

    // Stopped, it cannot change any more.
    t.ok("stop_plan", &named(&plan)).await;
    assert_eq!(
        t.refused("change_plan", &arguments).await,
        "This plan is stopped: it cannot change. Propose a new one."
    );
}
