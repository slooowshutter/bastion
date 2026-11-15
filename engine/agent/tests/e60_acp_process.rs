//! Tests of card E60, round 1: the ACP conversation (`acp::process`) over a
//! real child process, with no engine (CONTRACTS-5.md section 7, the ACP
//! rows of 19.2, and the waits of section 20 that are the conversation's).
//!
//! The child is `tests/opencode-acp/replay_agent.py`, or a small stand-in
//! for a wait, started by the process driver (`claude/driver.rs`). The test
//! plays the session manager: every line in both directions goes to the
//! ACP decoder (E52) in its order, with the notes `process`, `prompt`,
//! `turn`, `approval` and `exit`, and the events are read from it.
//!
//! The driver of today adds the flags of Claude to every command line, so
//! the child runs under `sh -c`, which drops them (the report of round 1
//! names the change that the driver needs for `opencode acp`).

mod replay;

use std::path::Path;
use std::time::{Duration, Instant};

use pitwall_agent::acp::process::{self, CHOOSE_MODEL, Configured, Conversation, OutputError, RETRY, Setup, Step, Waits};
use pitwall_agent::acp::wire::{self, Block};
use pitwall_agent::claude::driver::{AgentProcess, Output, Spec};
use pitwall_agent::decode::AgentKind;
use pitwall_agent::journal::Source;
use pitwall_agent::notes;
use pitwall_protocol::pb;
use pitwall_protocol::pb::agent_event::Body;
use replay::*;
use serde_json::{Value, json};
use tokio::sync::mpsc;

const DEEPSEEK: &str = "opencode/deepseek-v4.1-flash-free";
const REPLAY: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/opencode-acp/replay_agent.py");
/// The longest that a test waits for one thing of the agent: the Mac of the
/// gate can be loaded.
const PATIENCE: Duration = Duration::from_secs(60);
/// What a wait may take above its limit under load.
const MARGIN: Duration = Duration::from_secs(5);

/// A stand-in for an ACP agent that leaves one answer out. Its mode:
/// `silent` answers nothing; `no-session` answers only `initialize`;
/// `no-config` does not answer `session/set_config_option`; `no-cancel`
/// does not answer `session/prompt` and does not read `session/cancel`.
const STAND_IN: &str = r#"
import json, sys
mode = sys.argv[1]
options = [{"id": "model", "category": "model", "currentValue": "a/one",
            "options": [{"value": "a/one", "name": "One"}, {"value": "a/two", "name": "Two"}]}]
for line in sys.stdin:
    message = json.loads(line)
    method, id = message.get("method"), message.get("id")
    if method is None or id is None or mode == "silent":
        continue
    if method == "initialize":
        result = {"protocolVersion": 1, "agentCapabilities": {"loadSession": True}}
    elif method == "session/new" and mode != "no-session":
        result = {"sessionId": "s1", "configOptions": options}
    elif method == "session/set_config_option" and mode not in ("no-config", "no-session"):
        result = {"configOptions": options}
    else:
        continue
    print(json.dumps({"jsonrpc": "2.0", "id": id, "result": result}), flush=True)
"#;

/// A program for the driver that drops the arguments that the driver adds
/// (they are the arguments of `sh -c`) and runs `argv`. Not a script file:
/// on the loaded Mac of this card a new script file took 3 to 12 seconds to
/// start, which a wait of the handshake does not leave.
fn wrapper(argv: &[&str]) -> Vec<String> {
    let quoted: Vec<String> = argv
        .iter()
        .map(|arg| {
            assert!(!arg.contains('\''), "no quote in {arg}");
            format!("'{arg}'")
        })
        .collect();
    ["/bin/sh", "-c", &format!("exec {}", quoted.join(" ")), "wrapper"]
        .iter()
        .map(|arg| arg.to_string())
        .collect()
}

fn replay_agent(fixture: &str, process: u32) -> Vec<String> {
    let n = process.to_string();
    wrapper(&["python3", REPLAY, "--fixture", fixture, "--process", &n])
}

fn stand_in(mode: &str) -> Vec<String> {
    wrapper(&["python3", "-c", STAND_IN, mode])
}

fn waits() -> Waits {
    Waits::default()
}

fn hub(chat: &str) -> Value {
    wire::hub_server("/opt/pitwall/bin/pitwall", "/tmp/pitwall-root", chat)
}

/// A chat with one process of an ACP agent, as the session manager runs it.
struct Chat {
    process: Option<AgentProcess>,
    output: mpsc::Receiver<Output>,
    conversation: Conversation,
    live: Live,
    events: Vec<pb::AgentEvent>,
    /// Every line written to the agent, parsed.
    sent: Vec<Value>,
    /// Every step of the conversation, in order.
    steps: Vec<Step>,
    turns: usize,
    processes: usize,
    exited: bool,
}

impl Chat {
    fn new(program: &[String], cwd: &Path, setup: Setup, waits: Waits) -> Chat {
        let mut chat = Chat {
            process: None,
            output: mpsc::channel(1).1,
            conversation: Conversation::new(setup.clone(), waits),
            live: Live::new(AgentKind::Acp),
            events: Vec::new(),
            sent: Vec::new(),
            steps: Vec::new(),
            turns: 0,
            processes: 0,
            exited: false,
        };
        chat.spawn(program, cwd, setup, waits);
        chat
    }

    /// One more process of the same chat: the note `process`, then
    /// `initialize`.
    fn spawn(&mut self, program: &[String], cwd: &Path, setup: Setup, waits: Waits) {
        let spec = Spec {
            program: program.to_vec(),
            cwd: cwd.to_path_buf(),
            ..Spec::default()
        };
        let resume = !setup.session.is_empty();
        let (process, output) = AgentProcess::start(&spec, "chat").expect("the agent starts");
        self.processes += 1;
        let note = notes::process(process.pid(), "", resume, "a");
        self.events.extend(self.live.note(note));
        self.process = Some(process);
        self.output = output;
        self.exited = false;
        self.conversation = Conversation::new(setup, waits);
    }

    async fn begin(&mut self) {
        let steps = self.conversation.begin(Instant::now());
        self.apply(steps).await;
    }

    async fn write(&mut self, line: &[u8], record: Option<&[u8]>) {
        self.events.extend(self.live.push(Source::Sent, record.unwrap_or(line)));
        self.sent.push(serde_json::from_slice(line).expect("a sent line is JSON"));
        self.process
            .as_mut()
            .expect("a process")
            .write_line(line)
            .await
            .expect("the line is taken");
    }

    /// Does what the steps say, as the session manager does.
    async fn apply(&mut self, steps: Vec<Step>) {
        for step in steps {
            match &step {
                Step::Write(line) => self.write(line, None).await,
                Step::Notice { level, text } => {
                    let note = notes::notice(*level, text);
                    self.events.extend(self.live.note(note));
                }
                Step::Cancelled { id } => {
                    let note = notes::approval(
                        &format!("{}:{id}", self.processes),
                        pb::ApprovalOutcome::Cancelled,
                        pb::ApprovalBy::User,
                    );
                    self.events.extend(self.live.note(note));
                }
                _ => {}
            }
            self.steps.push(step);
        }
    }

    /// One thing that happens: a line of the agent, a wait that ends, or
    /// the end of the process.
    async fn next(&mut self, until: tokio::time::Instant) {
        let wake = self
            .conversation
            .deadline()
            .map(tokio::time::Instant::from_std)
            .map_or(until, |deadline| deadline.min(until));
        let got = tokio::time::timeout_at(wake, self.output.recv()).await;
        let steps = match got {
            Err(_) => {
                assert!(
                    tokio::time::Instant::now() < until,
                    "nothing came in {PATIENCE:?}: {:?}",
                    self.steps
                );
                self.conversation.on_time(Instant::now())
            }
            Ok(Some(Output::Line(line))) => {
                self.events.extend(self.live.push(Source::Agent, &line));
                self.conversation.on_line(&line, Instant::now())
            }
            Ok(Some(Output::Exit { code, signal })) => self.exit(code, signal.as_deref()),
            Ok(None) => self.exit(None, None),
            Ok(Some(other)) => panic!("the driver said {other:?}"),
        };
        self.apply(steps).await;
    }

    fn exit(&mut self, code: Option<i32>, signal: Option<&str>) -> Vec<Step> {
        assert!(!self.exited, "the process ended twice");
        self.exited = true;
        self.process = None;
        let note = notes::exit(code, signal, "stopped");
        self.events.extend(self.live.note(note));
        self.conversation.ended().map(Step::Failed).into_iter().collect()
    }

    /// Runs the chat until `done` holds.
    async fn until(&mut self, what: &str, done: impl Fn(&Chat) -> bool) {
        let limit = tokio::time::Instant::now() + PATIENCE;
        while !done(self) {
            assert!(!self.exited, "the process ended before {what}: {:?}", self.steps);
            if let Some(failed) = self.steps.iter().find(|step| matches!(step, Step::Failed(_))) {
                panic!("the start failed before {what}: {failed:?}");
            }
            assert!(tokio::time::Instant::now() < limit, "no {what} in {PATIENCE:?}: {:?}", self.steps);
            self.next(limit).await;
        }
    }

    /// Runs the chat until a step that `wanted` takes, and gives it. Steps
    /// before `from` do not count.
    async fn step(&mut self, what: &str, from: usize, wanted: impl Fn(&Step) -> bool) -> Step {
        let limit = tokio::time::Instant::now() + PATIENCE;
        loop {
            if let Some(found) = self.steps[from..].iter().find(|step| wanted(step)) {
                return found.clone();
            }
            assert!(!self.exited, "the process ended before {what}: {:?}", self.steps);
            assert!(tokio::time::Instant::now() < limit, "no {what} in {PATIENCE:?}: {:?}", self.steps);
            self.next(limit).await;
        }
    }

    async fn ready(&mut self) {
        self.until("the end of the handshake", |chat| chat.conversation.ready()).await;
    }

    fn ended_turns(&self) -> usize {
        self.steps.iter().filter(|step| **step == Step::TurnEnded).count()
    }

    /// The notes `prompt` and `turn`, then `session/prompt`.
    async fn prompt(&mut self, text: &str) {
        self.turns += 1;
        let blocks = [pb::PromptBlock {
            block: Some(pb::prompt_block::Block::Text(text.to_string())),
        }];
        let n = self.turns;
        for note in [
            notes::prompt(&prompt_id(n), &blocks),
            notes::turn(&turn_id(n), &prompt_id(n), &blocks),
        ] {
            self.events.extend(self.live.note(note));
        }
        let outgoing = self.conversation.prompt(&[Block::Text(text)], None).expect("the process is idle");
        self.write(&outgoing.line, outgoing.record.as_deref()).await;
    }

    async fn turn_ends(&mut self) {
        let want = self.turns;
        self.until("the end of the turn", move |chat| chat.ended_turns() >= want).await;
    }

    /// The owner's answer: the note `approval`, then the line with the
    /// option ID of the first choice of that kind (9.3).
    async fn answer(&mut self, kind: pb::ApprovalOption, outcome: pb::ApprovalOutcome) {
        let requested = self
            .events
            .iter()
            .rev()
            .find(|event| replay::kind(event) == "approval_requested")
            .map(|event| approval(event).clone())
            .expect("an approval");
        let choice = requested
            .choices
            .iter()
            .find(|choice| choice.kind() == kind)
            .expect("a choice of that kind")
            .clone();
        let note = notes::approval(&requested.request_id, outcome, pb::ApprovalBy::User);
        self.events.extend(self.live.note(note));
        let (_, id) = requested.request_id.split_once(':').expect("<n>:<id>");
        let line = self.conversation.answer(id, Some(&choice.id)).expect("the request is pending");
        self.write(&line, None).await;
    }

    async fn stop(&mut self) {
        if let Some(mut process) = self.process.take() {
            process.stop().await;
        }
        let limit = tokio::time::Instant::now() + PATIENCE;
        while !self.exited {
            self.next(limit).await;
        }
    }

    fn stored(&self) -> Vec<pb::AgentEvent> {
        self.events.iter().filter(|event| event.raw_ref.is_some()).cloned().collect()
    }

    /// The stored items of this kind, completed.
    fn items(&self, kind: pb::ItemKind) -> Vec<pb::Item> {
        self.stored()
            .iter()
            .filter(|event| replay::kind(event) == "item_completed")
            .map(|event| item(event).clone())
            .filter(|item| item.kind() == kind)
            .collect()
    }

    fn texts(&self) -> Vec<String> {
        self.items(pb::ItemKind::AssistantText).into_iter().map(|item| item.text).collect()
    }

    /// The last status of each tool call.
    fn calls(&self) -> Vec<pb::Item> {
        let mut last: Vec<pb::Item> = Vec::new();
        for call in self.items(pb::ItemKind::ToolCall) {
            last.retain(|item| item.item_id != call.item_id);
            last.push(call);
        }
        last
    }
}

/// The lines that the recorder sent in a process, and those that the
/// conversation sent, side by side as parsed JSON: the request IDs, and the
/// three fields that differ by design (`clientInfo`: the recorder named
/// itself; `cwd` and `mcpServers`: the folder and the hub of the test) are
/// left out, and so are the error answers of 7.6 (the recorder answered no
/// request of the agent).
fn assert_sent_as_recorded(scenario: &str, process: u64, sent: &[Value]) {
    let normal = |line: &Value| {
        let mut line = line.clone();
        if line.get("method").is_some() {
            line.as_object_mut().expect("an object").remove("id");
        }
        if let Some(params) = line.get_mut("params").and_then(Value::as_object_mut) {
            for key in ["clientInfo", "cwd", "mcpServers"] {
                params.remove(key);
            }
        }
        line
    };
    let recorded: Vec<Value> = lines(AgentKind::Acp, scenario, "sent")
        .iter()
        .filter(|line| line["p"] == process)
        .map(|line| normal(&parsed(line["line"].as_str().expect("line"))))
        .collect();
    let ours: Vec<Value> = sent.iter().filter(|line| line.get("error").is_none()).map(normal).collect();
    assert_eq!(ours, recorded, "{scenario}, process {process}");
}

/// The text of each recorded prompt of a process, in order.
fn recorded_prompts(scenario: &str, process: u64) -> Vec<String> {
    lines(AgentKind::Acp, scenario, "sent")
        .iter()
        .filter(|line| line["p"] == process)
        .map(|line| parsed(line["line"].as_str().expect("line")))
        .filter(|line| line["method"] == "session/prompt")
        .map(|line| line["params"]["prompt"][0]["text"].as_str().expect("a text").to_string())
        .collect()
}

fn chat_setup(cwd: &Path) -> Setup {
    Setup {
        name: "OpenCode".to_string(),
        version: "0.1.0".to_string(),
        cwd: cwd.display().to_string(),
        mcp_servers: vec![hub("chat-1")],
        model: DEEPSEEK.to_string(),
        ..Setup::default()
    }
}

/// A chat of a recording, up to the end of its handshake.
async fn recorded_chat(dir: &tempfile::TempDir, scenario: &str) -> Chat {
    let program = replay_agent(scenario, 1);
    let mut chat = Chat::new(&program, dir.path(), chat_setup(dir.path()), waits());
    chat.begin().await;
    chat.ready().await;
    chat
}

fn ids(sent: &[Value]) -> Vec<u64> {
    sent.iter()
        .filter(|line| line.get("method").is_some())
        .filter_map(|line| line["id"].as_u64())
        .collect()
}

// ------------------------------------------------------------ the rows of 19.2

#[tokio::test]
async fn e60_text_one_turn_answers_pong() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut chat = recorded_chat(&dir, "text").await;
    let prompt = &recorded_prompts("text", 1)[0];
    chat.prompt(prompt).await;
    chat.turn_ends().await;
    assert_sent_as_recorded("text", 1, &chat.sent);
    assert_eq!(ids(&chat.sent), [1, 2, 3, 4], "host IDs from 1 in the process");
    assert_eq!(chat.sent[1]["params"]["mcpServers"], json!([hub("chat-1")]));
    assert_eq!(chat.sent[1]["params"]["cwd"], dir.path().display().to_string());

    assert_eq!(chat.conversation.session(), "ses_e2fa67ab5ffe7fNyP9WfSsYc53");
    let started: Vec<pb::AgentEvent> = chat
        .stored()
        .into_iter()
        .filter(|event| replay::kind(event) == "session_started")
        .collect();
    assert_eq!(session_started(&started[0]).native_session_id, "ses_e2fa67ab5ffe7fNyP9WfSsYc53");
    assert_eq!(chat.texts(), ["pong"]);
    assert_eq!(end_of_turn(&chat.events, 1).status(), pb::TurnStatus::Completed);
    let last = chat
        .stored()
        .into_iter()
        .rev()
        .find(|event| replay::kind(event) == "session_state")
        .expect("a state");
    assert_eq!(state_of(&last), pb::SessionState::Idle);
    assert!(chat.conversation.images(), "promptCapabilities.image of the recording");
    chat.stop().await;
}

#[tokio::test]
async fn e60_permission_allow_runs_the_command() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut chat = recorded_chat(&dir, "permission-allow").await;
    chat.prompt(&recorded_prompts("permission-allow", 1)[0]).await;
    chat.until("the approval", |chat| {
        chat.events.iter().any(|event| replay::kind(event) == "approval_requested")
    })
    .await;
    let requested = chat
        .events
        .iter()
        .find(|event| replay::kind(event) == "approval_requested")
        .map(|event| approval(event).clone())
        .expect("an approval");
    assert_eq!(requested.request_id, "1:0");
    let kinds: Vec<pb::ApprovalOption> = requested.choices.iter().map(|choice| choice.kind()).collect();
    assert_eq!(
        kinds,
        [
            pb::ApprovalOption::AllowOnce,
            pb::ApprovalOption::AllowSession,
            pb::ApprovalOption::Deny
        ]
    );
    chat.answer(pb::ApprovalOption::AllowOnce, pb::ApprovalOutcome::AllowOnce).await;
    chat.turn_ends().await;
    assert_eq!(
        chat.sent.last(),
        Some(&json!({"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"selected","optionId":"once"}}}))
    );
    assert_sent_as_recorded("permission-allow", 1, &chat.sent);
    let calls = chat.calls();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].status(), pb::ToolStatus::Completed);
    assert_eq!(calls[0].output.trim(), "42");
    assert_eq!(chat.texts(), ["42"]);
    assert_eq!(end_of_turn(&chat.events, 1).status(), pb::TurnStatus::Completed);
    chat.stop().await;
}

#[tokio::test]
async fn e60_permission_deny_declines_the_call_and_ends_the_turn_with_no_text() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut chat = recorded_chat(&dir, "permission-deny").await;
    chat.prompt(&recorded_prompts("permission-deny", 1)[0]).await;
    chat.until("the approval", |chat| {
        chat.events.iter().any(|event| replay::kind(event) == "approval_requested")
    })
    .await;
    chat.answer(pb::ApprovalOption::Deny, pb::ApprovalOutcome::Deny).await;
    chat.turn_ends().await;
    assert_eq!(
        chat.sent.last(),
        Some(&json!({"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"selected","optionId":"reject"}}}))
    );
    assert_sent_as_recorded("permission-deny", 1, &chat.sent);
    let calls = chat.calls();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].status(), pb::ToolStatus::Declined);
    assert_eq!(end_of_turn(&chat.events, 1).status(), pb::TurnStatus::Completed);
    assert!(chat.texts().is_empty(), "OpenCode ends the turn with no text: {:?}", chat.texts());
    chat.stop().await;
}

#[tokio::test]
async fn e60_permission_edit_answers_the_write_request_with_an_error() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut chat = recorded_chat(&dir, "permission-edit").await;
    chat.prompt(&recorded_prompts("permission-edit", 1)[0]).await;
    chat.until("the approval", |chat| {
        chat.events.iter().any(|event| replay::kind(event) == "approval_requested")
    })
    .await;
    chat.answer(pb::ApprovalOption::AllowOnce, pb::ApprovalOutcome::AllowOnce).await;
    chat.turn_ends().await;
    let error = json!({"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"not supported by this host"}});
    assert!(chat.sent.contains(&error), "the answer of 7.6: {:?}", chat.sent);
    assert_sent_as_recorded("permission-edit", 1, &chat.sent);
    // The engine wrote no file: OpenCode did.
    assert!(!dir.path().join("hello.txt").exists());
    let calls = chat.calls();
    assert_eq!(calls[0].status(), pb::ToolStatus::Completed);
    assert_eq!(chat.texts(), ["done"]);
    assert_eq!(end_of_turn(&chat.events, 1).status(), pb::TurnStatus::Completed);
    // `fs/write_text_file` is expected: no `raw` and no notice for it (8.1).
    assert!(!chat.stored().iter().any(|event| matches!(replay::kind(event), "raw" | "notice")));
    chat.stop().await;
}

#[tokio::test]
async fn e60_cancel_keeps_the_text_that_came_and_the_session_goes_on() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut chat = recorded_chat(&dir, "cancel").await;
    let prompts = recorded_prompts("cancel", 1);
    chat.prompt(&prompts[0]).await;
    chat.until("the first text", |chat| {
        chat.events.iter().any(|event| match &event.body {
            Some(Body::ItemDelta(delta)) => delta.channel() == pb::DeltaChannel::Text,
            _ => false,
        })
    })
    .await;
    let before = chat.steps.len();
    let steps = chat.conversation.interrupt(Instant::now());
    chat.apply(steps).await;
    assert_eq!(
        chat.sent.last(),
        Some(&json!({"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb"}}))
    );
    chat.turn_ends().await;
    assert!(!chat.steps[before..].contains(&Step::Stop), "the turn ended in time");
    assert_eq!(end_of_turn(&chat.events, 1).status(), pb::TurnStatus::Interrupted);
    // The text that came is kept (8.2): every chunk of the answer before the cancel.
    let recorded: String = lines(AgentKind::Acp, "cancel", "frames")
        .iter()
        .map(|line| &line["json"]["params"]["update"])
        .filter(|update| update["sessionUpdate"] == "agent_message_chunk" && update["messageId"] == "msg_1d05bd7ce001IrmFG8xxMc57nD")
        .map(|update| update["content"]["text"].as_str().expect("a text"))
        .collect();
    assert!(recorded.starts_with("The history of tea"));
    assert_eq!(chat.texts(), [recorded]);
    assert_eq!(chat.items(pb::ItemKind::Reasoning).len(), 1, "the thought too");

    // The same session, the same process.
    chat.prompt(&prompts[1]).await;
    chat.turn_ends().await;
    assert_eq!(chat.texts().last().map(String::as_str), Some("pong"));
    assert_eq!(end_of_turn(&chat.events, 2).status(), pb::TurnStatus::Completed);
    assert_sent_as_recorded("cancel", 1, &chat.sent);
    assert_eq!(chat.processes, 1);
    chat.stop().await;
}

#[tokio::test]
async fn e60_hub_resume_the_hub_tool_then_a_resume_in_a_second_process() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut chat = recorded_chat(&dir, "hub-resume").await;
    assert_eq!(
        chat.sent[1]["params"]["mcpServers"],
        json!([{"name":"pitwall","command":"/opt/pitwall/bin/pitwall",
                "args":["--root","/tmp/pitwall-root","mcp","--chat","chat-1"],"env":[]}])
    );
    let prompts = recorded_prompts("hub-resume", 1);
    chat.prompt(&prompts[0]).await;
    chat.turn_ends().await;
    let calls = chat.calls();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].name, "mcp__pitwall__workspace_info");
    assert_eq!(calls[0].tool_kind(), pb::ToolKind::Mcp);
    assert_eq!(calls[0].status(), pb::ToolStatus::Completed);
    assert!(
        !chat.events.iter().any(|event| replay::kind(event) == "approval_requested"),
        "no question"
    );
    assert_eq!(chat.texts(), ["Branch: quince-branch; code word: quince-41."]);
    assert_sent_as_recorded("hub-resume", 1, &chat.sent);
    let session = chat.conversation.session().to_string();
    assert_eq!(session, "ses_e2f21a4eeffewnpUFLRsL0OAbR");
    chat.stop().await;

    // Process 2: the chat has a native session and the model of the recording.
    let first = chat.sent.len();
    let mut setup = chat_setup(dir.path());
    setup.session = session.clone();
    chat.spawn(&replay_agent("hub-resume", 2), dir.path(), setup, waits());
    chat.begin().await;
    chat.ready().await;
    let resume = &chat.sent[first + 1];
    assert_eq!(resume["method"], "session/resume");
    assert_eq!(resume["params"]["sessionId"], session);
    assert_eq!(resume["params"]["cwd"], dir.path().display().to_string());
    assert_eq!(resume["params"]["mcpServers"], json!([hub("chat-1")]));
    chat.prompt(&recorded_prompts("hub-resume", 2)[0]).await;
    chat.turn_ends().await;
    // No model change: the session kept its model.
    assert_sent_as_recorded("hub-resume", 2, &chat.sent[first..]);
    assert_eq!(ids(&chat.sent[first..]), [1, 2, 3], "a new series in the new process");
    assert_eq!(chat.texts().last().map(String::as_str), Some("quince-branch quince-41"));
    assert_eq!(end_of_turn(&chat.events, 2).status(), pb::TurnStatus::Completed);
    chat.stop().await;
}

// ------------------------------------------------------------ the waits of section 20

/// `AGENT_INIT_WAIT`: an agent that does not answer a request of the
/// handshake.
#[tokio::test]
async fn e60_a_request_of_the_handshake_with_no_answer_fails_the_start_at_its_wait() {
    let dir = tempfile::tempdir().expect("a folder");
    let wait = Duration::from_millis(400);
    let short = Waits {
        init_wait: wait,
        init_max: PATIENCE,
        ..waits()
    };
    let mut chat = Chat::new(&stand_in("silent"), dir.path(), chat_setup(dir.path()), short);
    let started = std::time::Instant::now();
    chat.begin().await;
    let failed = chat.step("the failure", 0, |step| matches!(step, Step::Failed(_))).await;
    let took = started.elapsed();
    let Step::Failed(failure) = failed else { unreachable!() };
    assert_eq!(failure.text, "OpenCode did not answer initialize in time.");
    assert_eq!(failure.action, RETRY);
    assert!(took >= wait && took < wait + MARGIN, "{took:?}");
    chat.stop().await;
}

/// `AGENT_INIT_MAX`: a handshake that is not done in time, here the start
/// of `list_models` (11.2), whose `session/new` gets no answer.
#[tokio::test]
async fn e60_the_start_of_list_models_fails_at_the_wait_of_the_whole_handshake() {
    let dir = tempfile::tempdir().expect("a folder");
    let max = Duration::from_millis(800);
    let short = Waits {
        init_wait: PATIENCE,
        init_max: max,
        ..waits()
    };
    let mut setup = chat_setup(dir.path());
    setup.models_only = true;
    let mut chat = Chat::new(&stand_in("no-session"), dir.path(), setup, short);
    let started = std::time::Instant::now();
    chat.begin().await;
    let failed = chat.step("the failure", 0, |step| matches!(step, Step::Failed(_))).await;
    let took = started.elapsed();
    let Step::Failed(failure) = failed else { unreachable!() };
    assert_eq!(failure.text, "OpenCode did not finish its start in time.");
    assert_eq!(failure.action, RETRY);
    assert!(took >= max && took < max + MARGIN, "{took:?}");
    chat.stop().await;
}

/// The same stand-in answers both steps of `list_models`: the process is
/// ready after step 2, with the list.
#[tokio::test]
async fn e60_the_start_of_list_models_is_ready_after_step_two() {
    let dir = tempfile::tempdir().expect("a folder");
    let mut setup = chat_setup(dir.path());
    setup.models_only = true;
    let mut chat = Chat::new(&stand_in("no-config"), dir.path(), setup, waits());
    chat.begin().await;
    chat.ready().await;
    let models: Vec<String> = chat.conversation.models().models.into_iter().map(|model| model.id).collect();
    assert_eq!(models, ["a/one", "a/two"]);
    assert!(
        chat.sent.iter().all(|line| line["method"] != "session/set_config_option"),
        "no step 3"
    );
    chat.stop().await;
}

/// `AGENT_INIT_WAIT` of a `session/set_config_option` after the handshake
/// (11.3): the row goes back, with the notice and `choose_model`. The wait
/// is also the one of each request of the handshake, so it leaves room for
/// the start of Python on a loaded Mac.
#[tokio::test]
async fn e60_a_model_change_with_no_answer_goes_back_at_its_wait() {
    let dir = tempfile::tempdir().expect("a folder");
    let wait = Duration::from_secs(3);
    let short = Waits {
        init_wait: wait,
        ..waits()
    };
    let mut setup = chat_setup(dir.path());
    setup.model = String::new();
    let mut chat = Chat::new(&stand_in("no-config"), dir.path(), setup, short);
    chat.begin().await;
    chat.ready().await;
    let before = chat.steps.len();
    let started = std::time::Instant::now();
    let steps = chat.conversation.configure("a/two", "", Instant::now()).expect("idle");
    chat.apply(steps).await;
    assert_eq!(chat.sent.last().expect("a line")["params"]["value"], "a/two");
    let configured = chat
        .step("the end of the change", before, |step| matches!(step, Step::Configured(_)))
        .await;
    let took = started.elapsed();
    assert_eq!(
        configured,
        Step::Configured(Configured::Refused {
            model: "a/one".to_string(),
            effort: String::new(),
            failure: process::Failure {
                text: "OpenCode did not take the model a/two.".to_string(),
                action: CHOOSE_MODEL
            }
        })
    );
    assert!(took >= wait && took < wait + MARGIN, "{took:?}");
    chat.stop().await;
}

/// `AGENT_INTERRUPT_WAIT`: a turn that does not end after an interrupt.
/// The process is stopped, and the note `exit` ends the turn.
#[tokio::test]
async fn e60_a_turn_that_does_not_end_after_an_interrupt_stops_the_process_at_its_wait() {
    let dir = tempfile::tempdir().expect("a folder");
    let wait = Duration::from_millis(500);
    let short = Waits {
        interrupt_wait: wait,
        ..waits()
    };
    let mut setup = chat_setup(dir.path());
    setup.model = String::new();
    let mut chat = Chat::new(&stand_in("no-cancel"), dir.path(), setup, short);
    chat.begin().await;
    chat.ready().await;
    chat.prompt("Go").await;
    let before = chat.steps.len();
    let started = std::time::Instant::now();
    let steps = chat.conversation.interrupt(Instant::now());
    chat.apply(steps).await;
    assert_eq!(chat.sent.last().expect("a line")["method"], "session/cancel");
    chat.step("the stop", before, |step| *step == Step::Stop).await;
    let took = started.elapsed();
    assert!(took >= wait && took < wait + MARGIN, "{took:?}");
    chat.stop().await;
    let end = end_of_turn(&chat.events, 1);
    assert_eq!(end.status(), pb::TurnStatus::Failed);
    assert_eq!(end.error_category, "process_exit");
}

// ------------------------------------------------------------ debug config and debug agent

fn short_command(script: &str) -> (AgentProcess, mpsc::Receiver<Output>) {
    let spec = Spec {
        program: vec!["/bin/sh".to_string(), "-c".to_string(), script.to_string(), "sh".to_string()],
        cwd: std::env::temp_dir(),
        ..Spec::default()
    };
    AgentProcess::start(&spec, "chat").expect("the command starts")
}

/// `AGENT_STATUS_WAIT` of `debug config` and `debug agent` (7.1): a
/// command that does not end.
#[tokio::test]
async fn e60_debug_config_that_does_not_end_fails_at_its_wait() {
    let wait = Duration::from_millis(400);
    let (process, output) = short_command("echo '{\"mcp\":'; exec sleep 30");
    let started = std::time::Instant::now();
    let got = process::command_output(process, output, wait).await;
    let took = started.elapsed();
    assert_eq!(got, Err(OutputError::Wait(wait)));
    assert!(took >= wait && took < wait + MARGIN, "{took:?}");
}

#[tokio::test]
async fn e60_debug_config_gives_the_names_and_a_failed_command_gives_none() {
    let printed = r#"printf '{\n  "mcp": {"gitnexus": {"type": "local"}, "a.b": {}},\n  "agent": {"review": {"permission": {"*": "allow"}}},\n  "provider": {"x": {"options": {"apiKey": "k"}}}\n}\n'"#;
    let (process, output) = short_command(printed);
    let bytes = process::command_output(process, output, PATIENCE).await.expect("the output");
    let names = wire::parse_config_names(&bytes).expect("one object");
    // The keys as `serde_json` gives them (sorted).
    assert_eq!(names.servers, ["a.b", "gitnexus"]);
    assert_eq!(names.agents, ["review"]);
    assert_eq!(wire::agents_to_check(&names), ["review"]);

    let (process, output) = short_command("echo '{}'; exit 1");
    assert_eq!(
        process::command_output(process, output, PATIENCE).await,
        Err(OutputError::Status {
            code: Some(1),
            signal: None
        })
    );
}

#[tokio::test]
async fn e60_debug_agent_with_ask_last_passes_and_a_hung_one_fails_at_its_wait() {
    let rules = r#"echo '{"name":"review","permission":[{"permission":"*","pattern":"*","action":"allow"},{"permission":"bash","pattern":"*","action":"ask"},{"permission":"edit","pattern":"*","action":"ask"}]}'"#;
    let (process, output) = short_command(rules);
    let bytes = process::command_output(process, output, PATIENCE).await.expect("the output");
    assert!(process::agent_asks(&bytes));

    let wait = Duration::from_millis(400);
    let (process, output) = short_command("exec sleep 30");
    let started = std::time::Instant::now();
    assert_eq!(process::command_output(process, output, wait).await, Err(OutputError::Wait(wait)));
    assert!(started.elapsed() < wait + MARGIN);
}
