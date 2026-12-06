//! Card E3008: a call of Chief's tools proves the process it comes from
//! (CONTRACTS-30.md 4.3). A real engine behind a real local socket, with its
//! `cli.token`, and the real `bastion mcp`: the binary of `bastion-cli`,
//! built before these tests (`cargo build -p bastion-cli`).
//!
//! The stand-in `claude` starts `bastion mcp` as its child, with the
//! arguments of its `--mcp-config`, as Claude Code starts an MCP server of
//! stdio. The test starts the same command as its own child: a process of
//! the owner that is not the agent of the chat, as an agent of another
//! workspace would be.

mod common;

use std::path::PathBuf;
use std::process::Stdio;
use std::time::{Duration, Instant};

use bastion_agent::tools::ChiefTool;
use bastion_core::{BUILD, Paths};
use bastion_net::conn::{self, Host, Via};
use bastion_net::devices::{CLI_DEVICE_ID, DeviceStore};
use bastion_net::local::LocalListener;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{PlanLaneState as LaneState, PlanStepKind as StepKind, PlanStepState as StepState};
use bastion_term::procinfo;
use common::codex_world::CodexWorld;
use common::engine_world::{EngineWorld, PATIENCE};
use common::write;
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::watch;

/// In the place of `claude`. Each prompt goes into `prompts.jsonl`.
///
/// - A gate: the file `gates/<name>` holds words. A prompt with these words
///   writes `gates/<name>.held` and waits for `gates/<name>.go`.
/// - Hub calls: `calls.json` maps words to JSON-RPC messages. A prompt with
///   the words starts `bastion mcp` as its child, with the arguments of the
///   entry `bastion` of its `--mcp-config`, sends the messages one by one,
///   and writes the replies to `hub.jsonl`, with its own pid and the pid of
///   the child.
/// - A prompt that asks for work (the task of a plan) makes one commit.
const AGENT: &str = r#"#!/usr/bin/env python3
import json, os, subprocess, sys, time, uuid
BIN = "BIN_FOLDER"
BASTION = "BASTION_TOOL"
def at(name):
    return os.path.join(BIN, name)
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
argv = sys.argv[1:]
if argv[:1] == ["--warm"]:
    sys.exit(0)
if "-p" in argv:
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
def hub(messages):
    config = json.loads(argv[argv.index("--mcp-config") + 1])
    args = config["mcpServers"]["bastion"]["args"]
    replies = []
    with open(at("mcp-stderr.log"), "a") as err:
        child = subprocess.Popen([BASTION] + args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err, text=True)
        for message in messages:
            child.stdin.write(json.dumps(message) + "\n")
            child.stdin.flush()
            line = child.stdout.readline()
            replies.append(json.loads(line) if line else None)
        child.stdin.close()
        child.wait(timeout=60)
    with open(at("hub.jsonl"), "a") as out:
        out.write(json.dumps({"chat": args[args.index("--chat") + 1], "agent": os.getpid(), "mcp": child.pid, "replies": replies}) + "\n")
COMMANDS = [{"name": "init", "description": "Initialize a new CLAUDE.md file with codebase documentation", "argumentHint": ""}]
usage = {"input_tokens": 1, "output_tokens": 1}
session = str(uuid.uuid4())
turns = 0
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"], "response": {"commands": COMMANDS}}})
    elif got.get("type") == "user":
        turns += 1
        content = got["message"]["content"]
        text = content if isinstance(content, str) else "\n".join(block.get("text", "") for block in content)
        with open(at("prompts.jsonl"), "a") as out:
            out.write(json.dumps({"cwd": os.getcwd(), "text": text}) + "\n")
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "2.1.322", "model": "script", "slash_commands": ["init"]})
        gates = at("gates")
        for name in sorted(os.listdir(gates)) if os.path.isdir(gates) else []:
            if "." in name:
                continue
            with open(os.path.join(gates, name)) as f:
                words = f.read()
            if words in text:
                with open(os.path.join(gates, name + ".held"), "a") as out:
                    out.write("%d\n" % os.getpid())
                deadline = time.time() + 120
                while time.time() < deadline and not os.path.exists(os.path.join(gates, name + ".go")):
                    time.sleep(0.02)
        if os.path.exists(at("calls.json")):
            with open(at("calls.json")) as f:
                calls = json.load(f)
            for words, messages in calls.items():
                if words in text:
                    hub(messages)
        if any(words in text for words in ("Commit this task alone", "Commit the fix", "Go on where you were: finish")):
            name = "work-%d-%d.txt" % (os.getpid(), turns)
            with open(name, "w") as out:
                out.write("done\n")
            subprocess.run(["git", "add", name], check=True, capture_output=True)
            subprocess.run(["git", "-c", "user.name=agent", "-c", "user.email=agent@example.com", "commit", "-q", "-m", name], check=True, capture_output=True)
        message = "msg_%d_%d" % (os.getpid(), turns)
        model_usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": message, "model": "script", "content": [{"type": "text", "text": "ready"}], "usage": usage}})
        emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": model_usage})
"#;

/// The prompt words that make the stand-in call its hub.
const READ_THE_HUB: &str = "Read the hub";

/// The words of the prompt of a review (CONTRACTS-30.md 8.6).
const REVIEW: &str = "You review the work";

/// The program `bastion` of this build, beside the folder of this test.
fn bastion() -> PathBuf {
    let exe = std::env::current_exe().expect("the path of this test");
    let tool = exe
        .parent()
        .and_then(|deps| deps.parent())
        .expect("the folder of the build")
        .join("bastion");
    assert!(tool.exists(), "no {}: run `cargo build -p bastion-cli` first", tool.display());
    tool
}

fn tools_list(id: u64) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/list"})
}

fn tools_call(id: u64, name: &str, arguments: Value) -> Value {
    json!({"jsonrpc": "2.0", "id": id, "method": "tools/call", "params": {"name": name, "arguments": arguments}})
}

/// The names of the reply of a `tools/list`, in its order.
fn names(reply: &Value) -> Vec<String> {
    reply["result"]["tools"]
        .as_array()
        .unwrap_or_else(|| panic!("no tools in {reply}"))
        .iter()
        .map(|tool| tool["name"].as_str().expect("a name").to_string())
        .collect()
}

/// The text of the reply of a `tools/call` that answered, and whether it
/// is an error of the tool.
fn answer(reply: &Value) -> (String, bool) {
    let result = &reply["result"];
    let text = result["content"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("no text in {reply}"));
    (text.to_string(), result["isError"].as_bool().unwrap_or(false))
}

/// The reply of a call of a tool that the hub does not know.
fn unknown(reply: &Value, name: &str) {
    assert_eq!(
        reply["error"]["message"].as_str(),
        Some(format!("unknown tool {name}").as_str()),
        "{reply}"
    );
}

/// Every tool of Chief that a thread has (all but `review_verdict`).
fn thread_tools() -> Vec<&'static str> {
    ChiefTool::ALL
        .iter()
        .filter(|tool| **tool != ChiefTool::ReviewVerdict)
        .map(|tool| tool.name())
        .collect()
}

/// One run of `bastion mcp` by the stand-in.
struct HubRun {
    chat: String,
    agent: u32,
    replies: Vec<Value>,
}

/// An engine with the git project `demo`, the stand-in `claude`, and its
/// local socket at the place of its root, where `bastion mcp` connects.
struct World {
    c: CodexWorld,
    _stopping: watch::Sender<bool>,
}

impl World {
    async fn new() -> World {
        let tool = bastion();
        let c = CodexWorld::new_on(EngineWorld::new("exit 1").await, "text", &["--hub-ready", "--only-hub"]).await;
        let claude = c.bin.join("claude");
        let script = AGENT
            .replace("BIN_FOLDER", &c.bin.to_string_lossy())
            .replace("BASTION_TOOL", &tool.to_string_lossy());
        write(&claude, &script);
        std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
        write(
            &c.w.top.join("root/state/settings.json"),
            &json!({ "agent_paths": { "codex": c.bin.join("codex") }, "claude_path": claude }).to_string(),
        );
        // A new program can take long to start the first time on a loaded
        // host: one run of each before the engine waits for them.
        tokio::task::spawn_blocking(move || {
            let warm = std::process::Command::new(&claude).arg("--warm").status();
            assert!(warm.is_ok_and(|status| status.success()), "the claude stand-in runs");
            let help = std::process::Command::new(&tool).arg("--help").stdout(Stdio::null()).status();
            assert!(help.is_ok_and(|status| status.success()), "bastion runs");
        })
        .await
        .expect("the warm-up");

        // The local socket and the token of the device `cli`, as `bastiond`
        // makes them.
        let paths = Paths::new(c.w.top.join("root"));
        let devices = DeviceStore::open(&paths.devices_file()).expect("the device store");
        let token = devices.issue(CLI_DEVICE_ID, "cli").expect("the token of the tool");
        write(&paths.cli_token(), &format!("{token}\n"));
        let (stopping, stopped) = watch::channel(false);
        let host = Host {
            name: "Test Host".into(),
            build: BUILD.into(),
            devices,
            registry: c.w.registry.clone(),
            stopping: stopped,
        };
        let listener = LocalListener::bind(&paths.socket()).expect("the local socket");
        tokio::spawn(async move {
            while let Ok((rx, tx)) = listener.accept().await {
                tokio::spawn(conn::serve(rx, tx, "local socket".into(), Via::Local, host.clone()));
            }
        });
        World { c, _stopping: stopping }
    }

    /// The stand-in sends `messages` through its own `bastion mcp` at each
    /// prompt with `words`.
    fn calls(&self, words: &str, messages: Vec<Value>) {
        let path = self.c.bin.join("calls.json");
        let mut calls: Value = std::fs::read_to_string(&path)
            .map(|text| serde_json::from_str(&text).expect("JSON"))
            .unwrap_or_else(|_| json!({}));
        calls[words] = Value::Array(messages);
        write(&path, &calls.to_string());
    }

    /// Each run of `bastion mcp` by the stand-in, oldest first.
    fn hub_runs(&self) -> Vec<HubRun> {
        std::fs::read_to_string(self.c.bin.join("hub.jsonl"))
            .unwrap_or_default()
            .lines()
            .map(|line| serde_json::from_str::<Value>(line).expect("JSON"))
            .map(|run| HubRun {
                chat: run["chat"].as_str().expect("chat").to_string(),
                agent: run["agent"].as_u64().and_then(|pid| u32::try_from(pid).ok()).expect("agent"),
                replies: run["replies"].as_array().expect("replies").clone(),
            })
            .collect()
    }

    /// The same `bastion mcp --chat <chat_id>` as the stand-in starts, as a
    /// child of this test: the replies to `messages`, sent one by one.
    async fn own_hub(&self, chat_id: &str, messages: &[Value]) -> Vec<Value> {
        let root = self.c.w.top.join("root");
        let mut child = tokio::process::Command::new(bastion())
            .arg("--root")
            .arg(&root)
            .args(["mcp", "--chat", chat_id])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .expect("bastion mcp");
        let mut input = child.stdin.take().expect("its input");
        let mut output = BufReader::new(child.stdout.take().expect("its output")).lines();
        let mut replies = Vec::new();
        for message in messages {
            input.write_all(format!("{message}\n").as_bytes()).await.expect("write");
            input.flush().await.expect("flush");
            let line = tokio::time::timeout(PATIENCE, output.next_line()).await.expect("a reply in time");
            let line = line.expect("read").expect("a line");
            replies.push(serde_json::from_str(&line).expect("a JSON reply"));
        }
        drop(input);
        let ended = tokio::time::timeout(PATIENCE, child.wait()).await.expect("bastion mcp ends");
        assert!(ended.is_ok_and(|status| status.success()), "bastion mcp ended well");
        replies
    }

    async fn run(&self, body: Body) -> Outcome {
        self.c.run(body).await.expect("the command")
    }

    /// Chief's project, as the app opens it: the ID of its workspace.
    async fn open_chief(&self) -> String {
        match self.run(Body::OpenChief(pb::OpenChief {})).await {
            Outcome::Chief(home) => home.workspace_id,
            other => panic!("open_chief: {other:?}"),
        }
    }

    async fn claude_chat(&self, workspace_id: &str) -> pb::Chat {
        let create = Body::CreateChat(pb::CreateChat {
            workspace_id: workspace_id.to_string(),
            agent: "claude".to_string(),
            ..Default::default()
        });
        match self.run(create).await {
            Outcome::Chat(chat) => chat,
            other => panic!("create_chat: {other:?}"),
        }
    }

    /// A prompt of the owner, and the wait for the end of the turn number
    /// `turn` of the chat.
    async fn turn(&self, chat_id: &str, turn: usize, words: &str) {
        self.c.send(chat_id, words).await;
        self.c.turns(chat_id, turn).await;
    }

    async fn until<T>(&self, what: &str, look: impl Fn() -> Option<T>) -> T {
        let deadline = Instant::now() + PATIENCE;
        loop {
            if let Some(seen) = look() {
                return seen;
            }
            assert!(Instant::now() < deadline, "never: {what}");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    fn engine_stops(&self) -> impl Future<Output = ()> + '_ {
        self.c.w.engine.stop_agents()
    }
}

/// True while the process `pid` runs.
fn alive(pid: u32) -> bool {
    procinfo::start_time(pid).is_ok()
}

/// The `bastion mcp` of the agent of a thread lists and calls Chief's
/// tools. The same command started by another process of the owner, while
/// that agent runs, gets the tools of a chat with no part of Chief: a call
/// of one of Chief's is an unknown tool, and `workspace_info` answers as
/// before.
#[tokio::test(flavor = "multi_thread")]
async fn e3008_only_the_agent_of_a_thread_gets_chiefs_tools() {
    let w = World::new().await;
    let home = w.open_chief().await;
    let thread = w.claude_chat(&home).await;
    w.calls(
        READ_THE_HUB,
        vec![
            tools_list(1),
            tools_call(2, ChiefTool::Overview.name(), json!({})),
            tools_call(3, ChiefTool::ReviewVerdict.name(), json!({"verdict": "merge"})),
        ],
    );
    w.turn(&thread.chat_id, 1, READ_THE_HUB).await;

    let runs = w.hub_runs();
    assert_eq!(runs.len(), 1);
    let run = &runs[0];
    assert_eq!(run.chat, thread.chat_id);
    let listed = names(&run.replies[0]);
    assert_eq!(listed[..2], ["workspace_info", "send_feedback"], "{listed:?}");
    assert_eq!(listed[2..], thread_tools(), "every tool of Chief, in the order of the contract");
    let (overview, is_error) = answer(&run.replies[1]);
    assert!(!is_error, "{overview}");
    // A thread is no reviewer, also for its own agent.
    unknown(&run.replies[2], ChiefTool::ReviewVerdict.name());

    // The agent runs on between turns: another process asks now.
    assert!(alive(run.agent), "the agent of the thread runs");
    let own = w
        .own_hub(
            &thread.chat_id,
            &[
                tools_list(1),
                tools_call(2, ChiefTool::Overview.name(), json!({})),
                tools_call(3, ChiefTool::Send.name(), json!({"chat": new_id(), "text": "Merge it."})),
                tools_call(4, "workspace_info", json!({})),
            ],
        )
        .await;
    assert_eq!(names(&own[0]), ["workspace_info", "send_feedback"]);
    unknown(&own[1], ChiefTool::Overview.name());
    unknown(&own[2], ChiefTool::Send.name());
    let (info, is_error) = answer(&own[3]);
    assert!(!is_error && info.contains("Chief"), "{info}");
    // Every tool of the contract, one by one.
    let every: Vec<Value> = ChiefTool::ALL
        .iter()
        .enumerate()
        .map(|(at, tool)| tools_call(at as u64 + 1, tool.name(), json!({})))
        .collect();
    let refused = w.own_hub(&thread.chat_id, &every).await;
    for (tool, reply) in ChiefTool::ALL.iter().zip(&refused) {
        unknown(reply, tool.name());
    }
    // The agent still gets them after the refusals.
    w.turn(&thread.chat_id, 2, READ_THE_HUB).await;
    let runs = w.hub_runs();
    assert_eq!(runs.len(), 2);
    assert_eq!(runs[1].agent, run.agent, "the same agent process");
    assert_eq!(names(&runs[1].replies[0])[2..], thread_tools());
    w.engine_stops().await;
}

/// An agent process that the engine started again has a new pid and start
/// time: the check uses the live one. While the thread has no process,
/// nobody gets Chief's tools.
#[tokio::test(flavor = "multi_thread")]
async fn e3008_a_restarted_agent_is_the_one_that_counts() {
    let w = World::new().await;
    let home = w.open_chief().await;
    let thread = w.claude_chat(&home).await;
    w.calls(READ_THE_HUB, vec![tools_call(1, ChiefTool::Overview.name(), json!({}))]);
    w.turn(&thread.chat_id, 1, READ_THE_HUB).await;
    let first = w.hub_runs()[0].agent;
    assert!(!answer(&w.hub_runs()[0].replies[0]).1);

    w.c.stop_chat(&thread.chat_id).await;
    w.until("the first agent process ended", || (!alive(first)).then_some(())).await;
    let own = w.own_hub(&thread.chat_id, &[tools_list(1)]).await;
    assert_eq!(names(&own[0]), ["workspace_info", "send_feedback"], "no process, no tool of Chief");

    w.turn(&thread.chat_id, 2, READ_THE_HUB).await;
    let runs = w.hub_runs();
    assert_eq!(runs.len(), 2);
    assert_ne!(runs[1].agent, first, "a new agent process");
    let (overview, is_error) = answer(&runs[1].replies[0]);
    assert!(!is_error, "{overview}");
    w.engine_stops().await;
}

/// The hub of a chat that is no thread and no reviewer answers every
/// caller as before: its own agent and another process get the same list,
/// and a tool of Chief is an unknown tool for both.
#[tokio::test(flavor = "multi_thread")]
async fn e3008_the_tools_of_a_chat_that_is_no_thread_are_the_same_for_any_caller() {
    let w = World::new().await;
    // Chief's project exists: its tools are offered, to threads only.
    w.open_chief().await;
    let chat = w.claude_chat(&w.c.workspace.workspace_id).await;
    let messages = vec![
        tools_list(1),
        tools_call(2, ChiefTool::Overview.name(), json!({})),
        tools_call(3, "workspace_info", json!({})),
    ];
    w.calls(READ_THE_HUB, messages.clone());
    w.turn(&chat.chat_id, 1, READ_THE_HUB).await;
    let runs = w.hub_runs();
    let own = w.own_hub(&chat.chat_id, &messages).await;
    for replies in [&runs[0].replies, &own] {
        assert_eq!(names(&replies[0]), ["workspace_info", "send_feedback", "run_agent"]);
        unknown(&replies[1], ChiefTool::Overview.name());
        let (info, is_error) = answer(&replies[2]);
        assert!(!is_error && info.contains("demo"), "{info}");
    }
    assert_eq!(runs[0].replies, own, "the same replies, word for word");
    w.engine_stops().await;
}

/// 8.6 rule 3 with 4.3: while the review step of a plan runs, the agent of
/// its reviewer gives the verdict through its own `bastion mcp`; the same
/// command started by another process gets no `review_verdict`.
#[tokio::test(flavor = "multi_thread")]
async fn e3008_only_the_agent_of_the_reviewer_gives_the_verdict() {
    let w = World::new().await;
    // The reviewer waits in its turn, so that its step runs while the test
    // asks; then it calls the hub.
    write(&w.c.bin.join("gates").join("review"), REVIEW);
    w.calls(
        REVIEW,
        vec![
            tools_list(1),
            tools_call(2, ChiefTool::ReviewVerdict.name(), json!({"verdict": "merge"})),
        ],
    );
    let plan = plan_of_one_lane(&w);
    let plan_id = plan.plan_id.clone();
    w.c.w.store.lock().expect("lock").put_plan(&plan).expect("the plan");
    match w.run(Body::StartPlan(pb::StartPlan { plan_id: plan_id.clone() })).await {
        Outcome::Plan(started) => assert_eq!(started.state(), pb::PlanState::Running),
        other => panic!("start_plan: {other:?}"),
    }

    let held = w.c.bin.join("gates").join("review.held");
    w.until("the reviewer is in its turn", || held.exists().then_some(())).await;
    let lane =
        w.c.w
            .store
            .lock()
            .expect("lock")
            .plan(&plan_id)
            .expect("read")
            .expect("the plan")
            .lanes[0]
            .clone();
    let review = lane.steps[0].clone();
    assert_eq!(
        (lane.state(), review.kind(), review.state()),
        (LaneState::Review, StepKind::Review, StepState::Running)
    );
    let own = w
        .own_hub(
            &review.chat_id,
            &[
                tools_list(1),
                tools_call(2, ChiefTool::ReviewVerdict.name(), json!({"verdict": "merge"})),
            ],
        )
        .await;
    assert!(
        !names(&own[0]).iter().any(|name| name == ChiefTool::ReviewVerdict.name()),
        "{}",
        own[0]
    );
    unknown(&own[1], ChiefTool::ReviewVerdict.name());
    // The agent of the lane's own chat is no reviewer either.
    assert_ne!(lane.chat_id, review.chat_id);

    write(&w.c.bin.join("gates").join("review.go"), "1");
    let run = w
        .until("the reviewer called its hub", || {
            w.hub_runs().into_iter().find(|run| run.chat == review.chat_id)
        })
        .await;
    assert!(names(&run.replies[0]).iter().any(|name| name == ChiefTool::ReviewVerdict.name()));
    let (said, is_error) = answer(&run.replies[1]);
    assert!(!is_error, "{said}");
    w.until("the verdict is kept", || {
        let plan = w.c.w.store.lock().expect("lock").plan(&plan_id).expect("read").expect("the plan");
        (plan.lanes[0].steps[0].state() == StepState::Done).then_some(())
    })
    .await;
    w.engine_stops().await;
}

/// A plan of one lane of one task on the project `demo`, with a review by
/// `claude`, as `propose_plan` leaves it.
fn plan_of_one_lane(w: &World) -> pb::Plan {
    let step = |kind: StepKind, state: StepState, agent: &str| pb::PlanStep {
        kind: kind as i32,
        state: state as i32,
        agent: agent.into(),
        ..Default::default()
    };
    let lane = pb::PlanLane {
        lane_id: new_id(),
        title: "the button".into(),
        project_id: w.c.project.project_id.clone(),
        tasks: vec![pb::PlanTask {
            task_id: new_id(),
            items: vec![1],
            title: "Make the button".into(),
            kind: "feature".into(),
            size: "S".into(),
            prompt: "Add the button to the page.".into(),
            state: pb::PlanTaskState::Waiting as i32,
            ..Default::default()
        }],
        steps: vec![
            step(StepKind::Review, StepState::Waiting, "claude"),
            step(StepKind::OwnerTest, StepState::Off, ""),
        ],
        agent: "claude".into(),
        state: LaneState::Waiting as i32,
        ..Default::default()
    };
    pb::Plan {
        plan_id: new_id(),
        thread_id: new_id(),
        title: "The button".into(),
        state: pb::PlanState::Proposed as i32,
        items: vec![pb::PlanItem {
            number: 1,
            said: "a button that starts a workspace".into(),
            kind: pb::PlanItemKind::Task as i32,
            ..Default::default()
        }],
        lanes: vec![lane],
        created_ms: 1_000,
        changed_ms: 1_000,
        ..Default::default()
    }
}
